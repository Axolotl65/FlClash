import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:fl_clash/core/controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

export 'cf_directions.dart';

const myPlanCfModeHeader = 'x-horizon-cf-mode';
const myPlanCfProxiesHeader = 'x-horizon-cf-proxies';
const defaultCloudflareProbeHost = 'www.cloudflare.com';
const defaultCloudflareDownloadHost = 'speed.cloudflare.com';
const defaultCloudflareDownloadPath = '/__down?bytes=1048576';

const int defaultCloudflareSampleCount = 48;
const List<int> cloudflareSampleCountOptions = <int>[24, 48, 96, 128, 256];
const int defaultCloudflareConcurrency = 8;
const int defaultCloudflareProbesPerIp = 2;
const int cloudflareBandwidthCapBytes = 1048576; // 1 MiB strict cap per IP
const int cloudflareAutoBandwidthCapBytes = 524288; // 512 KiB lightweight background cap
const Duration defaultCloudflareDownloadTimeout = Duration(seconds: 4);
const int defaultCloudflareDownloadTopCount = 3;

const _cfHkColos = <String>{'HKG'};
const _cfJpColos = <String>{'NRT', 'KIX', 'FUK', 'OKA'};
const _cfSgColos = <String>{'SIN'};
const _cfUsColos = <String>{
  'LAX', 'SJC', 'SEA', 'SFO', 'PDX', 'ORD', 'DFW', 'IAD', 'EWR', 'MIA',
  'ATL', 'DEN', 'PHX', 'LAS', 'BOS', 'IAH', 'MSP', 'DTW', 'SLC', 'SAN',
  'SMF', 'AUS', 'RDU', 'CLT', 'MCI', 'TPA', 'MCO', 'BNA', 'STL', 'PIT',
  'CMH', 'IND', 'CLE', 'BUF', 'HNL',
};

String? parseCfRayColoFromHeaders(String rawHeaders) {
  final match = RegExp(
    r'^cf-ray:\s*[^\r\n-]+-([A-Za-z]{3,5})\s*$',
    caseSensitive: false,
    multiLine: true,
  ).firstMatch(rawHeaders);
  return match?.group(1)?.toUpperCase();
}

String? cfRegionForColo(String? colo) {
  if (colo == null || colo.trim().isEmpty) return null;
  final code = colo.trim().toUpperCase();
  if (_cfHkColos.contains(code)) return 'HK';
  if (_cfJpColos.contains(code)) return 'JP';
  if (_cfSgColos.contains(code)) return 'SG';
  if (_cfUsColos.contains(code)) return 'US';
  return 'OTHER';
}

const officialCloudflareIpv4Cidrs = <String>[
  '104.16.0.0/13',
  '104.24.0.0/14',
  '172.64.0.0/13',
  '162.158.0.0/15',
  '188.114.96.0/20',
  '198.41.128.0/17',
  '141.101.64.0/18',
  '108.162.192.0/18',
  '190.93.240.0/20',
  '173.245.48.0/20',
  '103.21.244.0/22',
  '103.22.200.0/22',
  '103.31.4.0/22',
  '131.0.72.0/22',
  '197.234.240.0/22',
];

const officialCloudflareIpv6Cidrs = <String>[
  '2606:4700::/32',
  '2803:f800::/32',
  '2405:b500::/32',
  '2405:8100::/32',
  '2a06:98c0::/29',
  '2c0f:f248::/32',
  '2400:cb00::/32',
];

typedef CloudflareProbeCandidate = ({String ip, String cidr});

const curatedCloudflareProbeCandidates = <CloudflareProbeCandidate>[
  (ip: '104.16.132.229', cidr: '104.16.0.0/13'),
  (ip: '104.16.133.229', cidr: '104.16.0.0/13'),
  (ip: '104.17.147.22', cidr: '104.16.0.0/13'),
  (ip: '104.18.26.120', cidr: '104.16.0.0/13'),
  (ip: '104.20.157.240', cidr: '104.16.0.0/13'),
  (ip: '104.21.48.100', cidr: '104.16.0.0/13'),
  (ip: '104.24.16.42', cidr: '104.24.0.0/14'),
  (ip: '104.26.10.228', cidr: '104.24.0.0/14'),
  (ip: '172.64.147.154', cidr: '172.64.0.0/13'),
  (ip: '172.66.40.172', cidr: '172.64.0.0/13'),
  (ip: '172.67.74.226', cidr: '172.64.0.0/13'),
  (ip: '172.67.182.34', cidr: '172.64.0.0/13'),
  (ip: '162.159.135.42', cidr: '162.158.0.0/15'),
  (ip: '162.159.136.42', cidr: '162.158.0.0/15'),
  (ip: '162.159.192.1', cidr: '162.158.0.0/15'),
  (ip: '188.114.96.3', cidr: '188.114.96.0/20'),
  (ip: '188.114.97.3', cidr: '188.114.96.0/20'),
  (ip: '198.41.192.47', cidr: '198.41.128.0/17'),
];

int? _ipv4ToUint32(InternetAddress addr) {
  if (addr.type != InternetAddressType.IPv4) {
    return null;
  }
  final b = addr.rawAddress;
  if (b.length != 4) {
    return null;
  }
  return (b[0] << 24) | (b[1] << 16) | (b[2] << 8) | b[3];
}

String _uint32ToIpv4(int value) {
  return '${(value >> 24) & 0xFF}.${(value >> 16) & 0xFF}.${(value >> 8) & 0xFF}.${value & 0xFF}';
}

bool _bytesMatchCidr(Uint8List ipBytes, Uint8List netBytes, int prefix) {
  if (ipBytes.length != netBytes.length) {
    return false;
  }
  final maxBits = ipBytes.length * 8;
  if (prefix < 0 || prefix > maxBits) {
    return false;
  }
  if (prefix == 0) {
    return true;
  }
  final fullBytes = prefix ~/ 8;
  for (var i = 0; i < fullBytes; i++) {
    if (ipBytes[i] != netBytes[i]) {
      return false;
    }
  }
  final remBits = prefix % 8;
  if (remBits == 0) {
    return true;
  }
  final mask = (0xFF << (8 - remBits)) & 0xFF;
  return (ipBytes[fullBytes] & mask) == (netBytes[fullBytes] & mask);
}

bool _ipMatchesCidr(InternetAddress addr, String cidr) {
  final parts = cidr.trim().split('/');
  if (parts.length != 2) {
    return false;
  }
  final prefix = int.tryParse(parts[1].trim());
  final netAddr = InternetAddress.tryParse(parts[0].trim());
  if (prefix == null || netAddr == null || netAddr.type != addr.type) {
    return false;
  }
  return _bytesMatchCidr(addr.rawAddress, netAddr.rawAddress, prefix);
}

bool isOfficialCloudflareCidrIp(
  String rawIp, {
  List<String> customCidrs = const [],
}) {
  final parsed = InternetAddress.tryParse(rawIp.trim());
  if (parsed == null) {
    return false;
  }
  final official = parsed.type == InternetAddressType.IPv6
      ? officialCloudflareIpv6Cidrs
      : officialCloudflareIpv4Cidrs;
  for (final cidr in official) {
    if (_ipMatchesCidr(parsed, cidr)) {
      return true;
    }
  }
  for (final cidr in customCidrs) {
    if (_ipMatchesCidr(parsed, cidr)) {
      return true;
    }
  }
  return false;
}

bool _isPrivateOrReservedIpv4Int(int ipInt) {
  if (ipInt == 0) {
    return true;
  }
  final bytes = Uint8List.fromList([
    (ipInt >> 24) & 0xFF,
    (ipInt >> 16) & 0xFF,
    (ipInt >> 8) & 0xFF,
    ipInt & 0xFF,
  ]);
  const reservedCidrs = [
    '0.0.0.0/8',
    '10.0.0.0/8',
    '100.64.0.0/10',
    '127.0.0.0/8',
    '169.254.0.0/16',
    '172.16.0.0/12',
    '192.168.0.0/16',
    '198.18.0.0/15',
    '224.0.0.0/4',
    '240.0.0.0/4',
  ];
  for (final cidr in reservedCidrs) {
    final parts = cidr.split('/');
    final netBytes = InternetAddress.tryParse(parts[0])!.rawAddress;
    final prefix = int.parse(parts[1]);
    if (_bytesMatchCidr(bytes, netBytes, prefix)) {
      return true;
    }
  }
  return false;
}

bool _isPrivateOrReservedAddress(InternetAddress parsed) {
  if (parsed.isLoopback || parsed.isLinkLocal || parsed.isMulticast) {
    return true;
  }
  if (parsed.type == InternetAddressType.IPv4) {
    final ipInt = _ipv4ToUint32(parsed);
    return ipInt == null || _isPrivateOrReservedIpv4Int(ipInt);
  }
  final b = parsed.rawAddress;
  if (b.length != 16) {
    return true;
  }
  if (b.every((byte) => byte == 0) || (b[0] & 0xFE) == 0xFC) {
    return true;
  }
  // Reject IPv4-mapped IPv6 addresses pointing to private/reserved IPv4 space.
  final isIpv4Mapped =
      b.sublist(0, 10).every((byte) => byte == 0) &&
      b[10] == 0xFF &&
      b[11] == 0xFF;
  if (isIpv4Mapped) {
    final mappedInt = (b[12] << 24) | (b[13] << 16) | (b[14] << 8) | b[15];
    return _isPrivateOrReservedIpv4Int(mappedInt);
  }
  return false;
}

String? validateCustomCfIp(String raw, {bool isZh = true}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return isZh ? '请输入 Cloudflare IP 地址' : 'Enter a Cloudflare IP address';
  }
  final parsed = InternetAddress.tryParse(trimmed);
  if (parsed == null) {
    return isZh ? 'IP 地址格式无效' : 'Invalid IP address format';
  }
  if (parsed.isLoopback || parsed.isLinkLocal || parsed.isMulticast) {
    return isZh
        ? '不能使用回环、链路本地或组播 IP'
        : 'Loopback, link-local, or multicast IPs are not allowed';
  }
  if (parsed.type == InternetAddressType.IPv4) {
    final ipInt = _ipv4ToUint32(parsed);
    if (ipInt == null || ipInt == 0) {
      return isZh ? 'IP 地址无效' : 'Invalid IP address';
    }
    if (_isPrivateOrReservedIpv4Int(ipInt)) {
      return isZh
          ? '不能使用私有或保留网段 IP'
          : 'Private or reserved IP ranges are not allowed';
    }
  } else {
    if (_isPrivateOrReservedAddress(parsed)) {
      return isZh
          ? '不能使用未指定或私有 IPv6 地址'
          : 'Unspecified or private IPv6 addresses are not allowed';
    }
  }
  return null;
}

class _ParsedCidr {
  final String label;
  final bool ipv6;
  final Uint8List networkBytes;
  final int prefix;

  const _ParsedCidr({
    required this.label,
    required this.ipv6,
    required this.networkBytes,
    required this.prefix,
  });

  static _ParsedCidr? tryParse(String raw, {required bool ipv6}) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final slashIdx = trimmed.indexOf('/');
    final String addrStr;
    final int prefix;
    if (slashIdx < 0) {
      addrStr = trimmed;
      prefix = ipv6 ? 128 : 32;
    } else {
      addrStr = trimmed.substring(0, slashIdx).trim();
      final parsedPrefix = int.tryParse(trimmed.substring(slashIdx + 1).trim());
      if (parsedPrefix == null) {
        return null;
      }
      prefix = parsedPrefix;
    }
    final parsedAddr = InternetAddress.tryParse(addrStr);
    if (parsedAddr == null) {
      return null;
    }
    final isAddrV6 = parsedAddr.type == InternetAddressType.IPv6;
    if (isAddrV6 != ipv6) {
      return null;
    }
    if (ipv6) {
      if (prefix < 16 || prefix > 128) {
        return null;
      }
    } else {
      if (prefix < 8 || prefix > 32) {
        return null;
      }
    }
    final netBytes = Uint8List.fromList(parsedAddr.rawAddress);
    final fullBytes = prefix ~/ 8;
    final remBits = prefix % 8;
    if (fullBytes < netBytes.length) {
      if (remBits > 0) {
        final keepMask = (0xFF << (8 - remBits)) & 0xFF;
        netBytes[fullBytes] &= keepMask;
        for (var i = fullBytes + 1; i < netBytes.length; i++) {
          netBytes[i] = 0;
        }
      } else {
        for (var i = fullBytes; i < netBytes.length; i++) {
          netBytes[i] = 0;
        }
      }
    }
    final normalizedNetAddr = InternetAddress.fromRawAddress(netBytes);
    if (_isPrivateOrReservedAddress(normalizedNetAddr)) {
      return null;
    }
    return _ParsedCidr(
      label: '${normalizedNetAddr.address}/$prefix',
      ipv6: ipv6,
      networkBytes: netBytes,
      prefix: prefix,
    );
  }

  String? sampleValidHostIp(Random rng) {
    if (!ipv6) {
      final netInt =
          (networkBytes[0] << 24) |
          (networkBytes[1] << 16) |
          (networkBytes[2] << 8) |
          networkBytes[3];
      final int sampledInt;
      if (prefix == 32) {
        sampledInt = netInt;
      } else if (prefix == 31) {
        sampledInt = netInt | rng.nextInt(2);
      } else {
        final hostCount = 1 << (32 - prefix);
        // Avoid network address (offset 0) and broadcast address (hostCount - 1).
        final offset = 1 + rng.nextInt(hostCount - 2);
        sampledInt = netInt | offset;
      }
      if (_isPrivateOrReservedIpv4Int(sampledInt)) {
        return null;
      }
      return _uint32ToIpv4(sampledInt);
    }

    if (prefix == 128) {
      final addr = InternetAddress.fromRawAddress(networkBytes);
      return _isPrivateOrReservedAddress(addr) ? null : addr.address;
    }

    for (var attempt = 0; attempt < 4; attempt++) {
      final out = Uint8List.fromList(networkBytes);
      final startByte = prefix ~/ 8;
      final bitOffset = prefix % 8;
      var nonZeroSuffix = false;

      if (bitOffset != 0) {
        final keepMask = (0xFF << (8 - bitOffset)) & 0xFF;
        final hostMask = 0xFF ^ keepMask;
        final hostPart = rng.nextInt(256) & hostMask;
        if (hostPart != 0) {
          nonZeroSuffix = true;
        }
        out[startByte] = (out[startByte] & keepMask) | hostPart;
        for (var i = startByte + 1; i < 16; i++) {
          final byteVal = rng.nextInt(256);
          if (byteVal != 0) {
            nonZeroSuffix = true;
          }
          out[i] = byteVal;
        }
      } else {
        for (var i = startByte; i < 16; i++) {
          final byteVal = rng.nextInt(256);
          if (byteVal != 0) {
            nonZeroSuffix = true;
          }
          out[i] = byteVal;
        }
      }

      if (!nonZeroSuffix) {
        if (attempt < 3) {
          continue;
        }
        out[15] |= 1;
      }

      final addr = InternetAddress.fromRawAddress(out);
      if (!_isPrivateOrReservedAddress(addr)) {
        return addr.address;
      }
    }
    return null;
  }
}

/// Uniformly samples valid Cloudflare host IPs across official ASN CIDRs and
/// optional [customCidrs] from Horizon `cf_policy.custom_cidrs`.
///
/// IPv4 sampling skips network and broadcast addresses (`offset == 0` and
/// `offset == hostCount - 1` for `prefix <= 30`). IPv6 sampling always produces
/// a non-zero host suffix. Pass [random] for deterministic results in tests.
List<CloudflareProbeCandidate> sampleCloudflareIpsFromCidrs({
  required bool ipv6,
  required int count,
  List<String> customCidrs = const [],
  Random? random,
  bool includeOfficial = true,
}) {
  if (count <= 0) {
    return const [];
  }
  final rng = random ?? Random();

  final seenLabels = <String>{};
  final customPool = <_ParsedCidr>[];
  for (final raw in customCidrs) {
    final parsed = _ParsedCidr.tryParse(raw, ipv6: ipv6);
    if (parsed != null && seenLabels.add(parsed.label)) {
      customPool.add(parsed);
    }
  }

  final officialPool = <_ParsedCidr>[];
  if (includeOfficial) {
    final source = ipv6
        ? officialCloudflareIpv6Cidrs
        : officialCloudflareIpv4Cidrs;
    for (final raw in source) {
      final parsed = _ParsedCidr.tryParse(raw, ipv6: ipv6);
      if (parsed != null && seenLabels.add(parsed.label)) {
        officialPool.add(parsed);
      }
    }
  }

  customPool.shuffle(rng);
  officialPool.shuffle(rng);
  final pool = <_ParsedCidr>[...customPool, ...officialPool];
  if (pool.isEmpty) {
    return const [];
  }

  final sampled = <CloudflareProbeCandidate>[];
  final seenIps = <String>{};
  final maxAttempts = max(count * 16, pool.length * 16);
  var cursor = 0;

  for (
    var attempt = 0;
    attempt < maxAttempts && sampled.length < count;
    attempt++
  ) {
    final cidr = pool[cursor % pool.length];
    cursor++;
    final ip = cidr.sampleValidHostIp(rng);
    if (ip != null && seenIps.add(ip)) {
      sampled.add((ip: ip, cidr: cidr.label));
    }
  }

  sampled.shuffle(rng);
  return List.unmodifiable(sampled);
}

enum MyPlanCfProbeStage { latency, bandwidth }

class MyPlanCfProbeResult {
  final String ip;
  final String cidr;
  final String? colo;
  final int? tcpRttMs;
  final int? tlsRttMs;
  final int? httpsRttMs;
  final int? ttfbMs;
  final int? ttfbP95Ms;
  final int? jitterMs;
  final int? avgRttMs;
  final double lossRate;
  final int probeCount;
  final int successCount;
  final bool reachable;
  final String? error;
  final bool? h3Ok;
  final int? h3Ms;
  final double? downloadMbps;
  final int? downloadBytes;
  final String? downloadStatus;
  final String? downloadError;

  const MyPlanCfProbeResult({
    required this.ip,
    required this.cidr,
    this.colo,
    this.tcpRttMs,
    this.tlsRttMs,
    this.httpsRttMs,
    this.ttfbMs,
    this.ttfbP95Ms,
    this.jitterMs,
    int? avgRttMs,
    double? lossRate,
    this.probeCount = 1,
    int? successCount,
    required this.reachable,
    this.error,
    this.h3Ok,
    this.h3Ms,
    this.downloadMbps,
    this.downloadBytes,
    this.downloadStatus,
    this.downloadError,
  }) : avgRttMs = avgRttMs ?? ttfbMs ?? httpsRttMs ?? tcpRttMs,
       lossRate = lossRate ?? (reachable ? 0.0 : 1.0),
       successCount = successCount ?? (reachable ? probeCount : 0);

  String? get region => cfRegionForColo(colo);

  bool get stable => reachable && probeCount >= 2 && successCount == probeCount;

  int get effectiveRttMs => ttfbMs ?? avgRttMs ?? httpsRttMs ?? tcpRttMs ?? 999999;

  double? get downloadMBps =>
      downloadMbps == null ? null : downloadMbps! / 8.0;

  MyPlanCfProbeResult copyWith({
    String? colo,
    int? tcpRttMs,
    int? tlsRttMs,
    int? httpsRttMs,
    int? ttfbMs,
    int? ttfbP95Ms,
    int? jitterMs,
    int? avgRttMs,
    double? lossRate,
    int? probeCount,
    int? successCount,
    bool? reachable,
    String? error,
    bool? h3Ok,
    int? h3Ms,
    double? downloadMbps,
    int? downloadBytes,
    String? downloadStatus,
    String? downloadError,
  }) {
    return MyPlanCfProbeResult(
      ip: ip,
      cidr: cidr,
      colo: colo ?? this.colo,
      tcpRttMs: tcpRttMs ?? this.tcpRttMs,
      tlsRttMs: tlsRttMs ?? this.tlsRttMs,
      httpsRttMs: httpsRttMs ?? this.httpsRttMs,
      ttfbMs: ttfbMs ?? this.ttfbMs,
      ttfbP95Ms: ttfbP95Ms ?? this.ttfbP95Ms,
      jitterMs: jitterMs ?? this.jitterMs,
      avgRttMs: avgRttMs ?? this.avgRttMs,
      lossRate: lossRate ?? this.lossRate,
      probeCount: probeCount ?? this.probeCount,
      successCount: successCount ?? this.successCount,
      reachable: reachable ?? this.reachable,
      error: error ?? this.error,
      h3Ok: h3Ok ?? this.h3Ok,
      h3Ms: h3Ms ?? this.h3Ms,
      downloadMbps: downloadMbps ?? this.downloadMbps,
      downloadBytes: downloadBytes ?? this.downloadBytes,
      downloadStatus: downloadStatus ?? this.downloadStatus,
      downloadError: downloadError ?? this.downloadError,
    );
  }
}

typedef CfProbeResult = MyPlanCfProbeResult;

class MyPlanCfBandwidthProbeResult {
  final bool ok;
  final double? downloadMbps;
  final int bytes;
  final int elapsedMs;
  final String? error;

  const MyPlanCfBandwidthProbeResult({
    required this.ok,
    this.downloadMbps,
    this.bytes = 0,
    this.elapsedMs = 0,
    this.error,
  });
}

typedef MyPlanCfProbeFn =
    Future<MyPlanCfProbeResult> Function(
      String ip,
      String cidr,
      String sniHost,
      Duration timeout,
    );

typedef MyPlanCfBandwidthProbeFn =
    Future<MyPlanCfBandwidthProbeResult> Function(
      String ip,
      String downloadHost,
      Duration timeout,
      int maxBytes,
    );

Future<MyPlanCfProbeResult> defaultCloudflareHttpsProbe(
  String ip,
  String cidr,
  String sniHost,
  Duration timeout, {
  int port = 443,
  String? host,
}) async {
  Socket? rawSocket;
  SecureSocket? tlsSocket;
  final sw = Stopwatch()..start();
  try {
    final target = InternetAddress.tryParse(ip) ?? ip;
    if (Platform.isMacOS) {
      final metrics = await coreController.cfPhysicalProbe(
        ip: ip,
        sni: sniHost,
        host: host ?? sniHost,
        port: port,
        timeout: timeout,
      );
      final rtt = metrics['https'] as int;
      final colo = (metrics['colo'] as String?)?.trim().toUpperCase();
      return MyPlanCfProbeResult(
        ip: ip,
        cidr: cidr,
        colo: colo == null || colo.isEmpty ? null : colo,
        tcpRttMs: metrics['tcp'] as int,
        httpsRttMs: rtt,
        avgRttMs: rtt,
        lossRate: 0,
        reachable: true,
      );
    }
    rawSocket = await Socket.connect(target, port, timeout: timeout);
    final tcpMs = sw.elapsedMilliseconds;
    // Strict TLS verification (equivalent to skip-cert-verify: false).
    tlsSocket = await SecureSocket.secure(
      rawSocket,
      host: sniHost,
    ).timeout(timeout);
    rawSocket = null;
    tlsSocket.write(
      'HEAD /cdn-cgi/trace HTTP/1.1\r\n'
      'Host: ${host ?? sniHost}\r\n'
      'User-Agent: FlClash-CF-Probe\r\n'
      'Connection: close\r\n\r\n',
    );
    await tlsSocket.flush().timeout(timeout);
    final firstChunk = await tlsSocket.first.timeout(timeout);
    final httpsMs = sw.elapsedMilliseconds;
    final headLine = ascii.decode(firstChunk, allowInvalid: true);
    final statusMatch = RegExp(r'^HTTP/\d\.\d\s+(\d{3})').firstMatch(headLine);
    final status = statusMatch != null
        ? int.tryParse(statusMatch.group(1)!)
        : null;
    if (status == null || status < 200 || status >= 300) {
      return MyPlanCfProbeResult(
        ip: ip,
        cidr: cidr,
        tcpRttMs: tcpMs,
        httpsRttMs: httpsMs,
        avgRttMs: httpsMs,
        lossRate: 1.0,
        reachable: false,
        error: status == null ? 'invalid_http_response' : 'http_$status',
      );
    }
    final colo = parseCfRayColoFromHeaders(headLine);
    return MyPlanCfProbeResult(
      ip: ip,
      cidr: cidr,
      colo: colo,
      tcpRttMs: tcpMs,
      httpsRttMs: httpsMs,
      avgRttMs: httpsMs,
      lossRate: 0.0,
      reachable: true,
    );
  } catch (error) {
    return MyPlanCfProbeResult(
      ip: ip,
      cidr: cidr,
      lossRate: 1.0,
      reachable: false,
      error: error.runtimeType.toString(),
    );
  } finally {
    sw.stop();
    try {
      await tlsSocket?.close();
    } catch (_) {}
    try {
      await rawSocket?.close();
    } catch (_) {}
  }
}

int _findHeaderTerminator(List<int> buffer, int searchStart) {
  final start = max(0, searchStart);
  for (var i = start; i <= buffer.length - 4; i++) {
    if (buffer[i] == 13 &&
        buffer[i + 1] == 10 &&
        buffer[i + 2] == 13 &&
        buffer[i + 3] == 10) {
      return i;
    }
  }
  return -1;
}

/// Reads an HTTP response stream while strictly capping payload bytes at [maxBytes].
/// Cancels the stream and invokes [onAbort] immediately once [maxBytes] is reached
/// or [timeout] expires.
Future<({bool ok, int bytes, int elapsedMs, String? error})>
readCappedHttpDownloadStream(
  Stream<List<int>> stream, {
  int maxBytes = cloudflareBandwidthCapBytes,
  Duration timeout = defaultCloudflareDownloadTimeout,
  void Function()? onAbort,
}) async {
  final effectiveMaxBytes = maxBytes.clamp(1, cloudflareBandwidthCapBytes);
  final completer =
      Completer<({bool ok, int bytes, int elapsedMs, String? error})>();
  final sw = Stopwatch()..start();
  final headerBuf = <int>[];
  var headerParsed = false;
  var bodyBytes = 0;
  StreamSubscription<List<int>>? sub;
  Timer? timer;

  void finish({required bool ok, String? error, bool abortTransport = false}) {
    if (completer.isCompleted) {
      return;
    }
    timer?.cancel();
    sw.stop();
    if (abortTransport) {
      try {
        onAbort?.call();
      } catch (_) {}
    }
    unawaited(sub?.cancel() ?? Future<void>.value());
    completer.complete((
      ok: ok,
      bytes: bodyBytes,
      elapsedMs: max(1, sw.elapsedMilliseconds),
      error: error,
    ));
  }

  void handleBodyLength(int chunkLen) {
    if (chunkLen <= 0 || completer.isCompleted) {
      return;
    }
    final remaining = effectiveMaxBytes - bodyBytes;
    if (remaining > 0) {
      bodyBytes += chunkLen <= remaining ? chunkLen : remaining;
    }
    if (bodyBytes >= effectiveMaxBytes) {
      finish(ok: true, abortTransport: true);
    }
  }

  timer = Timer(timeout, () {
    if (bodyBytes > 0) {
      finish(ok: true, abortTransport: true);
    } else {
      finish(ok: false, error: 'timeout', abortTransport: true);
    }
  });

  sub = stream.listen(
    (chunk) {
      if (completer.isCompleted || chunk.isEmpty) {
        return;
      }
      if (headerParsed) {
        handleBodyLength(chunk.length);
        return;
      }
      final prevLen = headerBuf.length;
      headerBuf.addAll(chunk);
      if (headerBuf.length > 16384 &&
          _findHeaderTerminator(headerBuf, prevLen - 3) < 0) {
        finish(
          ok: false,
          error: 'header_too_large',
          abortTransport: true,
        );
        return;
      }
      final sepIdx = _findHeaderTerminator(headerBuf, prevLen - 3);
      if (sepIdx < 0) {
        return;
      }
      headerParsed = true;
      final headerText = ascii.decode(
        headerBuf.sublist(0, sepIdx),
        allowInvalid: true,
      );
      final statusMatch = RegExp(
        r'^HTTP/\d\.\d\s+(\d{3})',
      ).firstMatch(headerText);
      final status = statusMatch != null
          ? int.tryParse(statusMatch.group(1)!)
          : null;
      if (status == null || (status != 200 && status != 206)) {
        finish(
          ok: false,
          error: status == null ? 'invalid_http_response' : 'http_$status',
          abortTransport: true,
        );
        return;
      }
      final initialBodyLen = headerBuf.length - (sepIdx + 4);
      headerBuf.clear();
      if (initialBodyLen > 0) {
        handleBodyLength(initialBodyLen);
      }
    },
    onError: (Object err) {
      if (bodyBytes >= effectiveMaxBytes) {
        finish(ok: true);
      } else {
        finish(
          ok: false,
          error: err.runtimeType.toString(),
          abortTransport: true,
        );
      }
    },
    onDone: () {
      if (bodyBytes > 0) {
        finish(ok: true);
      } else {
        finish(
          ok: false,
          error: headerParsed ? 'empty_body' : 'invalid_http_response',
        );
      }
    },
    cancelOnError: true,
  );

  return completer.future;
}

Future<MyPlanCfBandwidthProbeResult> defaultCloudflareBandwidthProbe(
  String ip,
  String downloadHost,
  Duration timeout,
  int maxBytes, {
  String downloadPath = '',
}) async {
  final effectiveCap = maxBytes.clamp(1, cloudflareBandwidthCapBytes);
  final effectiveHost = downloadHost.trim().isEmpty
      ? defaultCloudflareDownloadHost
      : downloadHost.trim();
  final rawPath = downloadPath.trim();
  final effectivePath = rawPath.isEmpty
      ? '/__down?bytes=$effectiveCap'
      : (rawPath.startsWith('/') ? rawPath : '/$rawPath');
  Socket? rawSocket;
  SecureSocket? tlsSocket;
  final totalSw = Stopwatch()..start();
  try {
    final target = InternetAddress.tryParse(ip) ?? ip;
    if (Platform.isMacOS) {
      final metrics = await coreController.cfPhysicalProbe(
        ip: ip,
        sni: effectiveHost,
        host: effectiveHost,
        port: 443,
        timeout: timeout,
        bytes: effectiveCap,
        path: effectivePath,
      );
      final bytes = metrics['bytes'] as int;
      final ms = metrics['transfer'] as int;
      return MyPlanCfBandwidthProbeResult(
        ok: true,
        downloadMbps: bytes * 8 / (ms * 1000),
        bytes: bytes,
        elapsedMs: ms,
      );
    }
    rawSocket = await Socket.connect(target, 443, timeout: timeout);
    tlsSocket = await SecureSocket.secure(
      rawSocket,
      host: effectiveHost,
    ).timeout(timeout);
    rawSocket = null;
    tlsSocket.write(
      'GET $effectivePath HTTP/1.1\r\n'
      'Host: $effectiveHost\r\n'
      'Range: bytes=0-${effectiveCap - 1}\r\n'
      'User-Agent: FlClash-CF-Probe\r\n'
      'Connection: close\r\n\r\n',
    );
    await tlsSocket.flush().timeout(timeout);
    final result = await readCappedHttpDownloadStream(
      tlsSocket,
      maxBytes: effectiveCap,
      timeout: timeout,
      onAbort: () => tlsSocket?.destroy(),
    );
    if (!result.ok || result.bytes <= 0) {
      return MyPlanCfBandwidthProbeResult(
        ok: false,
        bytes: result.bytes,
        elapsedMs: result.elapsedMs,
        error: result.error ?? 'download_failed',
      );
    }
    final mbps = (result.bytes * 8.0) / (max(result.elapsedMs, 1) * 1000.0);
    return MyPlanCfBandwidthProbeResult(
      ok: true,
      downloadMbps: mbps,
      bytes: result.bytes,
      elapsedMs: result.elapsedMs,
    );
  } catch (error) {
    return MyPlanCfBandwidthProbeResult(
      ok: false,
      elapsedMs: max(1, totalSw.elapsedMilliseconds),
      error: error.runtimeType.toString(),
    );
  } finally {
    totalSw.stop();
    try {
      await tlsSocket?.close();
    } catch (_) {}
    try {
      await rawSocket?.close();
    } catch (_) {}
  }
}

MyPlanCfProbeResult _aggregateCandidateProbes(
  CloudflareProbeCandidate candidate,
  List<MyPlanCfProbeResult> probes,
) {
  if (probes.isEmpty) {
    return MyPlanCfProbeResult(
      ip: candidate.ip,
      cidr: candidate.cidr,
      probeCount: 0,
      successCount: 0,
      lossRate: 1.0,
      reachable: false,
      error: 'no_probes',
    );
  }
  final successes = [
    for (final p in probes)
      if (p.reachable) p,
  ];
  final total = probes.length;
  final okCount = successes.length;
  final loss = (total - okCount) / total;
  if (okCount == 0) {
    final firstErr = probes.map((p) => p.error).whereType<String>().firstOrNull;
    return MyPlanCfProbeResult(
      ip: candidate.ip,
      cidr: candidate.cidr,
      probeCount: total,
      successCount: 0,
      lossRate: 1.0,
      reachable: false,
      error: firstErr ?? 'unreachable',
    );
  }
  final avgRtt =
      (successes.fold<int>(0, (sum, item) => sum + item.effectiveRttMs) /
              okCount)
          .round();
  final tcpSamples = [
    for (final item in successes)
      if (item.tcpRttMs != null) item.tcpRttMs!,
  ];
  final httpsSamples = [
    for (final item in successes)
      if (item.httpsRttMs != null) item.httpsRttMs!,
  ];
  final avgTcp = tcpSamples.isEmpty
      ? null
      : (tcpSamples.reduce((a, b) => a + b) / tcpSamples.length).round();
  final avgHttps = httpsSamples.isEmpty
      ? null
      : (httpsSamples.reduce((a, b) => a + b) / httpsSamples.length).round();

  final colo = successes
      .map((item) => item.colo)
      .whereType<String>()
      .where((c) => c.isNotEmpty)
      .firstOrNull;

  return MyPlanCfProbeResult(
    ip: candidate.ip,
    cidr: candidate.cidr,
    colo: colo,
    tcpRttMs: avgTcp,
    httpsRttMs: avgHttps,
    avgRttMs: avgRtt,
    lossRate: loss,
    probeCount: total,
    successCount: okCount,
    reachable: true,
  );
}

String? selectAutomaticCfIp(
  List<MyPlanCfProbeResult> results, {
  String? current,
  List<String> preferredRegions = const [],
}) {
  if (preferredRegions.isNotEmpty) {
    String? bestPreferred;
    for (final result in results) {
      if (!result.stable) continue;
      final region = result.region;
      if (region != null && preferredRegions.contains(region)) {
        if (result.ip == current) return current;
        bestPreferred ??= result.ip;
      }
    }
    if (bestPreferred != null) return bestPreferred;
  }
  String? best;
  for (final result in results) {
    if (!result.stable) continue;
    if (result.ip == current) return current;
    best ??= result.ip;
  }
  return best;
}

int compareCfProbeResults(
  MyPlanCfProbeResult a,
  MyPlanCfProbeResult b, {
  List<String> preferredRegions = const [],
}) {
  if (a.reachable != b.reachable) {
    return a.reachable ? -1 : 1;
  }
  final lossCmp = a.lossRate.compareTo(b.lossRate);
  if (lossCmp != 0) {
    return lossCmp;
  }
  final aZero = a.downloadStatus == 'zero';
  final bZero = b.downloadStatus == 'zero';
  if (aZero != bZero) {
    return aZero ? 1 : -1;
  }
  if (preferredRegions.isNotEmpty) {
    final aRegion = a.region;
    final bRegion = b.region;
    final aPref = aRegion != null && preferredRegions.contains(aRegion);
    final bPref = bRegion != null && preferredRegions.contains(bRegion);
    if (aPref != bPref) {
      return aPref ? -1 : 1;
    }
  }
  final aScore = a.effectiveRttMs + ((a.jitterMs ?? 0) ~/ 2);
  final bScore = b.effectiveRttMs + ((b.jitterMs ?? 0) ~/ 2);
  if (aScore != bScore) {
    return aScore.compareTo(bScore);
  }
  final aH3 = a.h3Ok == true;
  final bH3 = b.h3Ok == true;
  if (aH3 != bH3) {
    return aH3 ? -1 : 1;
  }
  final aBw = a.downloadMbps ?? 0.0;
  final bBw = b.downloadMbps ?? 0.0;
  return bBw.compareTo(aBw);
}

int _compareCfProbeResults(MyPlanCfProbeResult a, MyPlanCfProbeResult b) =>
    compareCfProbeResults(a, b);

Future<List<MyPlanCfProbeResult>> probeCloudflareCandidates({
  List<CloudflareProbeCandidate> candidates = curatedCloudflareProbeCandidates,
  String sniHost = defaultCloudflareProbeHost,
  Duration timeout = const Duration(milliseconds: 2500),
  int concurrency = defaultCloudflareConcurrency,
  int probesPerIp = defaultCloudflareProbesPerIp,
  MyPlanCfProbeFn probeFn = defaultCloudflareHttpsProbe,
  void Function(MyPlanCfProbeResult result, int completed, int total)?
  onProgress,
}) async {
  if (candidates.isEmpty) {
    return const [];
  }
  final effectiveConcurrency = concurrency < 1
      ? 1
      : (concurrency > candidates.length ? candidates.length : concurrency);
  final effectiveProbesPerIp = probesPerIp < 1 ? 1 : probesPerIp;
  final effectiveHost = sniHost.trim().isEmpty
      ? defaultCloudflareProbeHost
      : sniHost.trim();
  final results = List<MyPlanCfProbeResult?>.filled(candidates.length, null);
  var nextIndex = 0;
  var completed = 0;

  Future<void> worker() async {
    while (true) {
      final index = nextIndex;
      if (index >= candidates.length) {
        return;
      }
      nextIndex++;
      final candidate = candidates[index];
      final samples = <MyPlanCfProbeResult>[];
      for (var p = 0; p < effectiveProbesPerIp; p++) {
        samples.add(
          await probeFn(
            candidate.ip,
            candidate.cidr,
            effectiveHost,
            timeout,
          ),
        );
      }
      final aggregated = _aggregateCandidateProbes(candidate, samples);
      results[index] = aggregated;
      completed++;
      onProgress?.call(aggregated, completed, candidates.length);
    }
  }

  await Future.wait([
    for (var i = 0; i < effectiveConcurrency; i++) worker(),
  ]);

  final finalized = [for (final item in results) ?item];
  finalized.sort(_compareCfProbeResults);
  return List.unmodifiable(finalized);
}

/// Runs the two-stage low-traffic Cloudflare IP optimizer inspired by CloudflareST:
/// - Stage 1: Multi-probe latency & loss check across sampled ASN/CIDR candidates.
/// - Stage 2 (opt-in via [enableDownloadTest]): Strictly capped <= 1 MB per IP
///   across only the Top [downloadTopCount] (3) Stage-1 winners.
Future<List<MyPlanCfProbeResult>> runCloudflareTwoStageProbe({
  List<CloudflareProbeCandidate>? candidates,
  bool ipv6 = false,
  int sampleCount = defaultCloudflareSampleCount,
  List<String> customCidrs = const [],
  List<String> preferredRegions = const [],
  Random? random,
  String sniHost = defaultCloudflareProbeHost,
  Duration timeout = const Duration(milliseconds: 2500),
  int concurrency = defaultCloudflareConcurrency,
  int probesPerIp = defaultCloudflareProbesPerIp,
  bool enableDownloadTest = false,
  String downloadHost = defaultCloudflareDownloadHost,
  Duration downloadTimeout = defaultCloudflareDownloadTimeout,
  int downloadMaxBytes = cloudflareBandwidthCapBytes,
  int downloadTopCount = defaultCloudflareDownloadTopCount,
  double? stopAtMbps,
  MyPlanCfProbeFn probeFn = defaultCloudflareHttpsProbe,
  MyPlanCfBandwidthProbeFn bandwidthProbeFn = defaultCloudflareBandwidthProbe,
  void Function(
    MyPlanCfProbeStage stage,
    int completed,
    int total,
    MyPlanCfProbeResult? latest,
  )?
  onStageProgress,
}) async {
  final effectiveCandidates =
      candidates ??
      sampleCloudflareIpsFromCidrs(
        ipv6: ipv6,
        count: sampleCount,
        customCidrs: customCidrs,
        random: random,
      );
  if (effectiveCandidates.isEmpty) {
    return const [];
  }

  final rawStage1 = await probeCloudflareCandidates(
    candidates: effectiveCandidates,
    sniHost: sniHost,
    timeout: timeout,
    concurrency: concurrency,
    probesPerIp: probesPerIp,
    probeFn: probeFn,
    onProgress: (result, completed, total) {
      onStageProgress?.call(
        MyPlanCfProbeStage.latency,
        completed,
        total,
        result,
      );
    },
  );
  final stage1 = List<MyPlanCfProbeResult>.from(rawStage1)
    ..sort(
      (a, b) =>
          compareCfProbeResults(a, b, preferredRegions: preferredRegions),
    );

  if (!enableDownloadTest) {
    return List.unmodifiable(stage1);
  }

  final effectiveTopCount = downloadTopCount.clamp(1, defaultCloudflareDownloadTopCount);
  final topIndices = <int>[];
  for (var i = 0; i < stage1.length && topIndices.length < effectiveTopCount; i++) {
    if (stage1[i].reachable) {
      topIndices.add(i);
    }
  }
  if (topIndices.isEmpty) {
    return List.unmodifiable(stage1);
  }

  final effectiveCap = downloadMaxBytes.clamp(1, cloudflareBandwidthCapBytes);
  final effectiveDownloadHost = downloadHost.trim().isEmpty
      ? defaultCloudflareDownloadHost
      : downloadHost.trim();
  final updated = List<MyPlanCfProbeResult>.from(stage1);

  for (var step = 0; step < topIndices.length; step++) {
    final idx = topIndices[step];
    final current = updated[idx];
    final bw = await bandwidthProbeFn(
      current.ip,
      effectiveDownloadHost,
      downloadTimeout,
      effectiveCap,
    );
    final nextItem = current.copyWith(
      downloadMbps: bw.ok ? bw.downloadMbps : null,
      downloadBytes: bw.bytes.clamp(0, effectiveCap),
      downloadError: bw.ok ? null : (bw.error ?? 'download_failed'),
    );
    updated[idx] = nextItem;
    onStageProgress?.call(
      MyPlanCfProbeStage.bandwidth,
      step + 1,
      topIndices.length,
      nextItem,
    );
    if (stopAtMbps != null &&
        stopAtMbps > 0 &&
        bw.ok &&
        (bw.downloadMbps ?? 0) >= stopAtMbps) {
      break;
    }
  }

  updated.sort(
    (a, b) => compareCfProbeResults(a, b, preferredRegions: preferredRegions),
  );
  return List.unmodifiable(updated);
}

const _listEq = ListEquality<String>();

class MyPlanCfSubscriptionMetadata {
  final String mode;
  final List<String> proxies;

  const MyPlanCfSubscriptionMetadata({
    this.mode = 'off',
    this.proxies = const [],
  });

  static String normalizeMode(Object? raw) {
    if (raw is! String) {
      return 'off';
    }
    final trimmed = raw.trim().toLowerCase();
    if (trimmed == 'opt_in' || trimmed == 'force_global' || trimmed == 'off') {
      return trimmed;
    }
    return 'off';
  }

  static List<String> parseProxyHeader(Object? raw) {
    if (raw is List) {
      return parseProxyHeader(raw.join(','));
    }
    if (raw is! String || raw.trim().isEmpty) {
      return const [];
    }
    final seen = <String>{};
    final result = <String>[];
    for (final part in raw.split(',')) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        result.add(trimmed);
      }
    }
    return List.unmodifiable(result);
  }

  Map<String, Object?> toJson() => {
    'mode': mode,
    'proxies': proxies,
  };

  factory MyPlanCfSubscriptionMetadata.fromJson(Map<String, Object?> json) {
    return MyPlanCfSubscriptionMetadata(
      mode: normalizeMode(json['mode']),
      proxies: parseProxyHeader(json['proxies']),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is MyPlanCfSubscriptionMetadata &&
        other.mode == mode &&
        _listEq.equals(other.proxies, proxies);
  }

  @override
  int get hashCode => Object.hash(mode, _listEq.hash(proxies));
}

class MyPlanCfHeaderCache {
  MyPlanCfHeaderCache._();

  static final MyPlanCfHeaderCache instance = MyPlanCfHeaderCache._();

  final Map<int, MyPlanCfSubscriptionMetadata> _byProfileId = {};

  static String _profileKey(int profileId) =>
      'my_plan_cf_sub_meta_v1_$profileId';

  MyPlanCfSubscriptionMetadata? getMemoryByProfileId(int profileId) =>
      _byProfileId[profileId];

  Future<void> save({
    required int profileId,
    String? url,
    required MyPlanCfSubscriptionMetadata metadata,
  }) async {
    _byProfileId[profileId] = metadata;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _profileKey(profileId),
        jsonEncode(metadata.toJson()),
      );
    } catch (_) {
      // Best-effort cache in constrained/test environments.
    }
  }

  Future<MyPlanCfSubscriptionMetadata?> load(
    int profileId, {
    String? url,
  }) async {
    if (_byProfileId[profileId] case final cached?) {
      return cached;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_profileKey(profileId));
      if (raw == null || raw.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final meta = MyPlanCfSubscriptionMetadata.fromJson(
          Map<String, Object?>.from(decoded),
        );
        _byProfileId[profileId] = meta;
        return meta;
      }
    } catch (_) {}
    return null;
  }

  Future<void> remove(int profileId) async {
    _byProfileId.remove(profileId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_profileKey(profileId));
    } catch (_) {}
  }

  void clearMemory() {
    _byProfileId.clear();
  }
}
