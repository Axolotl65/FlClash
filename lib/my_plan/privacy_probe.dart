import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'models.dart';

const defaultDomesticStunHost = 'stun.miwifi.com';
const defaultOverseasStunHost = 'stun.cloudflare.com';
const defaultStunPort = 3478;
const defaultDnsCheckDomains = <String>[
  'www.google.com',
  'api.openai.com',
  'www.cloudflare.com',
];

const int stunHeaderSize = 20;
const int stunTransactionIdLength = 12;
const int stunMessageTypeBindingRequest = 0x0001;
const int stunMessageTypeBindingResponse = 0x0101;
const int stunMagicCookie = 0x2112A442;
const int stunAttrMappedAddress = 0x0001;
const int stunAttrXorMappedAddress = 0x0020;

const _magicCookieBytes = <int>[0x21, 0x12, 0xA4, 0x42];
const _stringListEq = ListEquality<String>();

enum PrivacyProbeStatus {
  pass,
  warn,
  fail;

  static PrivacyProbeStatus parse(Object? raw) {
    if (raw is String) {
      switch (raw.trim().toLowerCase()) {
        case 'pass':
          return PrivacyProbeStatus.pass;
        case 'fail':
          return PrivacyProbeStatus.fail;
        case 'warn':
          return PrivacyProbeStatus.warn;
      }
    }
    return PrivacyProbeStatus.warn;
  }

  String get wireName => name;

  static PrivacyProbeStatus worst(Iterable<PrivacyProbeStatus> statuses) {
    var current = PrivacyProbeStatus.pass;
    for (final status in statuses) {
      if (status == PrivacyProbeStatus.fail) {
        return PrivacyProbeStatus.fail;
      }
      if (status == PrivacyProbeStatus.warn) {
        current = PrivacyProbeStatus.warn;
      }
    }
    return current;
  }
}

enum StunEndpointOutcome {
  reachable,
  blocked,
  dnsFailed,
  error;

  static StunEndpointOutcome parse(Object? raw) {
    if (raw is String) {
      for (final value in StunEndpointOutcome.values) {
        if (value.name == raw.trim()) {
          return value;
        }
      }
    }
    return StunEndpointOutcome.error;
  }
}

class StunMappedEndpoint {
  final String ip;
  final int port;
  final InternetAddressType family;
  final bool isXorMapped;

  const StunMappedEndpoint({
    required this.ip,
    required this.port,
    required this.family,
    required this.isXorMapped,
  });

  @override
  bool operator ==(Object other) {
    return other is StunMappedEndpoint &&
        other.ip == ip &&
        other.port == port &&
        other.family == family &&
        other.isXorMapped == isXorMapped;
  }

  @override
  int get hashCode => Object.hash(ip, port, family, isXorMapped);
}

Uint8List generateStunTransactionId([Random? random]) {
  final rng = random ?? Random.secure();
  final out = Uint8List(stunTransactionIdLength);
  for (var i = 0; i < out.length; i++) {
    out[i] = rng.nextInt(256);
  }
  return out;
}

/// Builds a valid 20-byte RFC 5389 STUN Binding Request.
Uint8List buildStunBindingRequest({Uint8List? transactionId}) {
  final txnId = transactionId ?? generateStunTransactionId();
  if (txnId.length != stunTransactionIdLength) {
    throw ArgumentError.value(
      txnId.length,
      'transactionId',
      'STUN transaction ID must be $stunTransactionIdLength bytes',
    );
  }
  final packet = Uint8List(stunHeaderSize);
  final bd = ByteData.sublistView(packet);
  bd.setUint16(0, stunMessageTypeBindingRequest, Endian.big);
  bd.setUint16(2, 0, Endian.big);
  bd.setUint32(4, stunMagicCookie, Endian.big);
  packet.setRange(8, stunHeaderSize, txnId);
  return packet;
}

/// Parses an RFC 5389 Binding Response (`0x0101`), preferring
/// `XOR-MAPPED-ADDRESS` (`0x0020`) and falling back to `MAPPED-ADDRESS` (`0x0001`).
StunMappedEndpoint? parseStunBindingResponse(
  Uint8List packet, {
  required Uint8List expectedTransactionId,
}) {
  if (expectedTransactionId.length != stunTransactionIdLength ||
      packet.length < stunHeaderSize) {
    return null;
  }
  final bd = ByteData.sublistView(packet);
  final msgType = bd.getUint16(0, Endian.big);
  final msgLen = bd.getUint16(2, Endian.big);
  final cookie = bd.getUint32(4, Endian.big);
  if (msgType != stunMessageTypeBindingResponse ||
      cookie != stunMagicCookie ||
      msgLen % 4 != 0 ||
      stunHeaderSize + msgLen > packet.length) {
    return null;
  }
  for (var i = 0; i < stunTransactionIdLength; i++) {
    if (packet[8 + i] != expectedTransactionId[i]) {
      return null;
    }
  }

  final end = stunHeaderSize + msgLen;
  var offset = stunHeaderSize;
  StunMappedEndpoint? fallbackMapped;

  while (offset + 4 <= end) {
    final attrType = bd.getUint16(offset, Endian.big);
    final attrLen = bd.getUint16(offset + 2, Endian.big);
    final valueStart = offset + 4;
    final valueEnd = valueStart + attrLen;
    if (valueEnd > end) {
      return null;
    }
    if (attrType == stunAttrXorMappedAddress) {
      final xorEndpoint = _decodeStunAddressAttr(
        packet: packet,
        valueStart: valueStart,
        attrLen: attrLen,
        xorDecode: true,
        transactionId: expectedTransactionId,
      );
      if (xorEndpoint != null) {
        return xorEndpoint;
      }
    } else if (attrType == stunAttrMappedAddress && fallbackMapped == null) {
      fallbackMapped = _decodeStunAddressAttr(
        packet: packet,
        valueStart: valueStart,
        attrLen: attrLen,
        xorDecode: false,
        transactionId: expectedTransactionId,
      );
    }
    final paddedLen = (attrLen + 3) & ~3;
    offset = valueStart + paddedLen;
  }

  return fallbackMapped;
}

StunMappedEndpoint? _decodeStunAddressAttr({
  required Uint8List packet,
  required int valueStart,
  required int attrLen,
  required bool xorDecode,
  required Uint8List transactionId,
}) {
  if (attrLen < 8) {
    return null;
  }
  final familyCode = packet[valueStart + 1];
  final bd = ByteData.sublistView(packet);
  final rawPort = bd.getUint16(valueStart + 2, Endian.big);
  final port = xorDecode ? (rawPort ^ (stunMagicCookie >> 16)) : rawPort;

  if (familyCode == 0x01) {
    if (attrLen < 8) {
      return null;
    }
    final rawIp = Uint8List(4);
    for (var i = 0; i < 4; i++) {
      final b = packet[valueStart + 4 + i];
      rawIp[i] = xorDecode ? (b ^ _magicCookieBytes[i]) : b;
    }
    final addr = InternetAddress.fromRawAddress(
      rawIp,
      type: InternetAddressType.IPv4,
    );
    return StunMappedEndpoint(
      ip: addr.address,
      port: port,
      family: InternetAddressType.IPv4,
      isXorMapped: xorDecode,
    );
  }

  if (familyCode == 0x02) {
    if (attrLen < 20) {
      return null;
    }
    final rawIp = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      final b = packet[valueStart + 4 + i];
      if (!xorDecode) {
        rawIp[i] = b;
      } else {
        final keyByte = i < 4 ? _magicCookieBytes[i] : transactionId[i - 4];
        rawIp[i] = b ^ keyByte;
      }
    }
    final addr = InternetAddress.fromRawAddress(
      rawIp,
      type: InternetAddressType.IPv6,
    );
    return StunMappedEndpoint(
      ip: addr.address,
      port: port,
      family: InternetAddressType.IPv6,
      isXorMapped: xorDecode,
    );
  }

  return null;
}

class StunProbeResult {
  final String label;
  final String host;
  final int port;
  final List<String> resolvedIps;
  final StunEndpointOutcome outcome;
  final PrivacyProbeStatus status;
  final String? mappedIp;
  final int? mappedPort;
  final int? latencyMs;
  final String summary;

  const StunProbeResult({
    required this.label,
    required this.host,
    required this.port,
    this.resolvedIps = const [],
    required this.outcome,
    required this.status,
    this.mappedIp,
    this.mappedPort,
    this.latencyMs,
    required this.summary,
  });

  bool get reachable => outcome == StunEndpointOutcome.reachable;

  Map<String, Object?> toJson() => {
    'label': label,
    'host': host,
    'port': port,
    'resolved_ips': resolvedIps,
    'outcome': outcome.name,
    'status': status.wireName,
    if (mappedIp != null) 'mapped_ip': mappedIp,
    if (mappedPort != null) 'mapped_port': mappedPort,
    if (latencyMs != null) 'latency_ms': latencyMs,
    'summary': summary,
  };

  factory StunProbeResult.fromJson(Map<String, Object?> json) {
    final rawIps = json['resolved_ips'];
    return StunProbeResult(
      label: json['label'] is String ? json['label'] as String : '',
      host: json['host'] is String ? json['host'] as String : '',
      port: json['port'] is int ? json['port'] as int : defaultStunPort,
      resolvedIps: rawIps is List
          ? List.unmodifiable([
              for (final ip in rawIps)
                if (ip is String) ip,
            ])
          : const [],
      outcome: StunEndpointOutcome.parse(json['outcome']),
      status: PrivacyProbeStatus.parse(json['status']),
      mappedIp: json['mapped_ip'] as String?,
      mappedPort: json['mapped_port'] as int?,
      latencyMs: json['latency_ms'] as int?,
      summary: json['summary'] is String ? json['summary'] as String : '',
    );
  }

  @override
  bool operator ==(Object other) {
    return other is StunProbeResult &&
        other.label == label &&
        other.host == host &&
        other.port == port &&
        _stringListEq.equals(other.resolvedIps, resolvedIps) &&
        other.outcome == outcome &&
        other.status == status &&
        other.mappedIp == mappedIp &&
        other.mappedPort == mappedPort &&
        other.latencyMs == latencyMs &&
        other.summary == summary;
  }

  @override
  int get hashCode => Object.hash(
    label,
    host,
    port,
    _stringListEq.hash(resolvedIps),
    outcome,
    status,
    mappedIp,
    mappedPort,
    latencyMs,
    summary,
  );
}

class DnsLeakCheckResult {
  final PrivacyProbeStatus status;
  final List<String> domainsChecked;
  final Map<String, List<String>> resolvedIpsByDomain;
  final bool fakeIpDetected;
  final bool unexpectedIpv6Detected;
  final String summary;

  const DnsLeakCheckResult({
    required this.status,
    this.domainsChecked = const [],
    this.resolvedIpsByDomain = const {},
    this.fakeIpDetected = false,
    this.unexpectedIpv6Detected = false,
    required this.summary,
  });

  Map<String, Object?> toJson() => {
    'status': status.wireName,
    'domains_checked': domainsChecked,
    'resolved_ips_by_domain': resolvedIpsByDomain,
    'fake_ip_detected': fakeIpDetected,
    'unexpected_ipv6_detected': unexpectedIpv6Detected,
    'summary': summary,
  };

  factory DnsLeakCheckResult.fromJson(Map<String, Object?> json) {
    final rawDomains = json['domains_checked'];
    final rawMap = json['resolved_ips_by_domain'];
    final parsedMap = <String, List<String>>{};
    if (rawMap is Map) {
      for (final entry in rawMap.entries) {
        if (entry.key is String && entry.value is List) {
          parsedMap[entry.key as String] = List.unmodifiable([
            for (final ip in entry.value as List)
              if (ip is String) ip,
          ]);
        }
      }
    }
    return DnsLeakCheckResult(
      status: PrivacyProbeStatus.parse(json['status']),
      domainsChecked: rawDomains is List
          ? List.unmodifiable([
              for (final d in rawDomains)
                if (d is String) d,
            ])
          : const [],
      resolvedIpsByDomain: Map.unmodifiable(parsedMap),
      fakeIpDetected: json['fake_ip_detected'] == true,
      unexpectedIpv6Detected: json['unexpected_ipv6_detected'] == true,
      summary: json['summary'] is String ? json['summary'] as String : '',
    );
  }
}

class LocalPrivacyProbeReport {
  final PrivacyProbeStatus status;
  final DateTime checkedAt;
  final String stunPolicy;
  final bool clientIpv6Enabled;
  final StunProbeResult domesticStun;
  final StunProbeResult overseasStun;
  final DnsLeakCheckResult dnsLeakCheck;
  final MyPlanPrivacyAuditReport? serverAudit;
  final String summary;

  const LocalPrivacyProbeReport({
    required this.status,
    required this.checkedAt,
    required this.stunPolicy,
    required this.clientIpv6Enabled,
    required this.domesticStun,
    required this.overseasStun,
    required this.dnsLeakCheck,
    this.serverAudit,
    required this.summary,
  });

  Map<String, Object?> toJson() => {
    'status': status.wireName,
    'checked_at': checkedAt.toUtc().toIso8601String(),
    'stun_policy': stunPolicy,
    'client_ipv6_enabled': clientIpv6Enabled,
    'domestic_stun': domesticStun.toJson(),
    'overseas_stun': overseasStun.toJson(),
    'dns_leak_check': dnsLeakCheck.toJson(),
    if (serverAudit != null) 'server_audit': serverAudit!.toJson(),
    'summary': summary,
  };

  factory LocalPrivacyProbeReport.fromJson(Map<String, Object?> json) {
    final rawServer = json['server_audit'];
    return LocalPrivacyProbeReport(
      status: PrivacyProbeStatus.parse(json['status']),
      checkedAt:
          DateTime.tryParse(json['checked_at']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      stunPolicy: MyPlanSmartRouting.normalizeStunPolicy(json['stun_policy']),
      clientIpv6Enabled: json['client_ipv6_enabled'] == true,
      domesticStun: StunProbeResult.fromJson(
        Map<String, Object?>.from((json['domestic_stun'] as Map?) ?? const {}),
      ),
      overseasStun: StunProbeResult.fromJson(
        Map<String, Object?>.from((json['overseas_stun'] as Map?) ?? const {}),
      ),
      dnsLeakCheck: DnsLeakCheckResult.fromJson(
        Map<String, Object?>.from(
          (json['dns_leak_check'] as Map?) ?? const {},
        ),
      ),
      serverAudit: rawServer is Map
          ? MyPlanPrivacyAuditReport.fromJson(
              Map<String, Object?>.from(rawServer),
            )
          : null,
      summary: json['summary'] is String ? json['summary'] as String : '',
    );
  }
}

class PrivacyProbeScheduler {
  const PrivacyProbeScheduler._();

  static bool isIntervalEnabled(int intervalHours) {
    return intervalHours > 0 &&
        myPlanPrivacyCheckIntervals.contains(intervalHours);
  }

  static bool isDue({
    required int intervalHours,
    required DateTime? lastCheckedAt,
    DateTime? now,
  }) {
    if (!isIntervalEnabled(intervalHours)) {
      return false;
    }
    if (lastCheckedAt == null) {
      return true;
    }
    final current = (now ?? DateTime.now()).toUtc();
    return current.difference(lastCheckedAt.toUtc()) >=
        Duration(hours: intervalHours);
  }

  static Duration? nextDelay({
    required int intervalHours,
    required DateTime? lastCheckedAt,
    DateTime? now,
  }) {
    if (!isIntervalEnabled(intervalHours)) {
      return null;
    }
    if (lastCheckedAt == null) {
      return Duration.zero;
    }
    final current = (now ?? DateTime.now()).toUtc();
    final elapsed = current.difference(lastCheckedAt.toUtc());
    final remaining = Duration(hours: intervalHours) - elapsed;
    return remaining.isNegative ? Duration.zero : remaining;
  }
}

typedef MyPlanDnsLookupFn = Future<List<InternetAddress>> Function(String host);
typedef MyPlanUdpStunExchangeFn =
    Future<Uint8List?> Function(
      InternetAddress address,
      int port,
      Uint8List requestPacket,
      Duration timeout,
    );
typedef MyPlanServerPrivacyAuditFn =
    Future<MyPlanPrivacyAuditReport?> Function();

Future<List<InternetAddress>> defaultMyPlanDnsLookup(String host) {
  return InternetAddress.lookup(host).timeout(const Duration(seconds: 3));
}

Future<Uint8List?> defaultMyPlanUdpStunExchange(
  InternetAddress address,
  int port,
  Uint8List requestPacket,
  Duration timeout,
) async {
  RawDatagramSocket? socket;
  final completer = Completer<Uint8List?>();
  StreamSubscription<RawSocketEvent>? subscription;
  Timer? timer;
  try {
    final bindAddr = address.type == InternetAddressType.IPv6
        ? InternetAddress.anyIPv6
        : InternetAddress.anyIPv4;
    socket = await RawDatagramSocket.bind(bindAddr, 0).timeout(timeout);
    subscription = socket.listen(
      (event) {
        if (event == RawSocketEvent.read && !completer.isCompleted) {
          final datagram = socket?.receive();
          if (datagram != null && datagram.data.isNotEmpty) {
            completer.complete(Uint8List.fromList(datagram.data));
          }
        }
      },
      onError: (_) {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(null);
        }
      },
    );
    timer = Timer(timeout, () {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    });
    final sent = socket.send(requestPacket, address, port);
    if (sent <= 0 && !completer.isCompleted) {
      completer.complete(null);
    }
    return await completer.future;
  } catch (_) {
    return null;
  } finally {
    timer?.cancel();
    await subscription?.cancel();
    socket?.close();
  }
}

bool isMihomoFakeIpV4(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) {
    return false;
  }
  final raw = address.rawAddress;
  return raw.length == 4 && raw[0] == 198 && (raw[1] == 18 || raw[1] == 19);
}

bool isMihomoFakeIpV6(InternetAddress address) {
  if (address.type != InternetAddressType.IPv6) {
    return false;
  }
  final raw = address.rawAddress;
  return raw.length == 16 && (raw[0] & 0xFE) == 0xFC;
}

bool _isLoopbackOrUnspecified(InternetAddress address) {
  if (address.isLoopback) {
    return true;
  }
  return address.rawAddress.every((b) => b == 0);
}

bool _isPublicUnicastIpv6(InternetAddress address) {
  if (address.type != InternetAddressType.IPv6) {
    return false;
  }
  if (_isLoopbackOrUnspecified(address) ||
      address.isLinkLocal ||
      address.isMulticast ||
      isMihomoFakeIpV6(address)) {
    return false;
  }
  return true;
}

class MyPlanPrivacyProbeRunner {
  final MyPlanDnsLookupFn dnsLookup;
  final MyPlanUdpStunExchangeFn udpExchange;
  final DateTime Function() now;
  final Uint8List Function() transactionIdGenerator;
  final Duration timeout;
  final String domesticStunHost;
  final String overseasStunHost;
  final int stunPort;
  final List<String> dnsCheckDomains;

  const MyPlanPrivacyProbeRunner({
    this.dnsLookup = defaultMyPlanDnsLookup,
    this.udpExchange = defaultMyPlanUdpStunExchange,
    this.now = _defaultNowUtc,
    this.transactionIdGenerator = generateStunTransactionId,
    this.timeout = const Duration(seconds: 3),
    this.domesticStunHost = defaultDomesticStunHost,
    this.overseasStunHost = defaultOverseasStunHost,
    this.stunPort = defaultStunPort,
    this.dnsCheckDomains = defaultDnsCheckDomains,
  });

  static DateTime _defaultNowUtc() => DateTime.now().toUtc();

  Future<LocalPrivacyProbeReport> runProbe({
    String stunPolicy = 'cn_direct_else_proxy',
    bool clientIpv6Enabled = false,
    MyPlanServerPrivacyAuditFn? runServerAudit,
  }) async {
    final normalizedPolicy = MyPlanSmartRouting.normalizeStunPolicy(stunPolicy);
    final domesticFuture = _probeSingleStun(
      label: 'domestic',
      host: domesticStunHost,
      port: stunPort,
    );
    final overseasFuture = _probeSingleStun(
      label: 'overseas',
      host: overseasStunHost,
      port: stunPort,
    );
    final dnsFuture = checkOverseasDns(clientIpv6Enabled: clientIpv6Enabled);
    final serverAuditFuture = runServerAudit != null
        ? runServerAudit().catchError((_) => null)
        : Future<MyPlanPrivacyAuditReport?>.value(null);

    final domesticRaw = await domesticFuture;
    final overseasRaw = await overseasFuture;
    final dnsLeakCheck = await dnsFuture;
    final serverAudit = await serverAuditFuture;

    final evaluatedDomestic = _evaluateDomesticStun(domesticRaw);
    final evaluatedOverseas = _evaluateOverseasStun(
      overseasRaw,
      domesticMappedIp: evaluatedDomestic.mappedIp,
      stunPolicy: normalizedPolicy,
    );

    final serverStatus = switch (serverAudit?.overallStatus) {
      'fail' => PrivacyProbeStatus.fail,
      'warn' => PrivacyProbeStatus.warn,
      _ => PrivacyProbeStatus.pass,
    };

    final overall = PrivacyProbeStatus.worst([
      evaluatedDomestic.status,
      evaluatedOverseas.status,
      dnsLeakCheck.status,
      if (serverAudit != null && serverAudit.hasReport) serverStatus,
    ]);

    final summary = _buildReportSummary(
      overall: overall,
      overseas: evaluatedOverseas,
      dns: dnsLeakCheck,
      serverAudit: serverAudit,
    );

    return LocalPrivacyProbeReport(
      status: overall,
      checkedAt: now().toUtc(),
      stunPolicy: normalizedPolicy,
      clientIpv6Enabled: clientIpv6Enabled,
      domesticStun: evaluatedDomestic,
      overseasStun: evaluatedOverseas,
      dnsLeakCheck: dnsLeakCheck,
      serverAudit: serverAudit,
      summary: summary,
    );
  }

  Future<StunProbeResult> _probeSingleStun({
    required String label,
    required String host,
    required int port,
  }) async {
    List<InternetAddress> addresses;
    try {
      addresses = await dnsLookup(host);
    } catch (_) {
      return StunProbeResult(
        label: label,
        host: host,
        port: port,
        outcome: StunEndpointOutcome.dnsFailed,
        status: PrivacyProbeStatus.warn,
        summary: 'DNS 解析失败',
      );
    }
    if (addresses.isEmpty) {
      return StunProbeResult(
        label: label,
        host: host,
        port: port,
        outcome: StunEndpointOutcome.dnsFailed,
        status: PrivacyProbeStatus.warn,
        summary: '未解析到可用地址',
      );
    }
    final resolvedIps = List<String>.unmodifiable([
      for (final addr in addresses) addr.address,
    ]);
    final targetAddr = addresses.firstWhere(
      (addr) => addr.type == InternetAddressType.IPv4,
      orElse: () => addresses.first,
    );
    final txnId = transactionIdGenerator();
    final reqPacket = buildStunBindingRequest(transactionId: txnId);
    final sw = Stopwatch()..start();
    final respBytes = await udpExchange(targetAddr, port, reqPacket, timeout);
    sw.stop();
    if (respBytes == null) {
      return StunProbeResult(
        label: label,
        host: host,
        port: port,
        resolvedIps: resolvedIps,
        outcome: StunEndpointOutcome.blocked,
        status: PrivacyProbeStatus.warn,
        latencyMs: sw.elapsedMilliseconds,
        summary: 'UDP STUN 请求已超时或被拦截',
      );
    }
    final endpoint = parseStunBindingResponse(
      respBytes,
      expectedTransactionId: txnId,
    );
    if (endpoint == null) {
      return StunProbeResult(
        label: label,
        host: host,
        port: port,
        resolvedIps: resolvedIps,
        outcome: StunEndpointOutcome.error,
        status: PrivacyProbeStatus.warn,
        latencyMs: sw.elapsedMilliseconds,
        summary: 'STUN 响应格式无效',
      );
    }
    return StunProbeResult(
      label: label,
      host: host,
      port: port,
      resolvedIps: resolvedIps,
      outcome: StunEndpointOutcome.reachable,
      status: PrivacyProbeStatus.pass,
      mappedIp: endpoint.ip,
      mappedPort: endpoint.port,
      latencyMs: sw.elapsedMilliseconds,
      summary: '返回映射地址 ${endpoint.ip}:${endpoint.port}',
    );
  }

  StunProbeResult _evaluateDomesticStun(StunProbeResult raw) {
    if (raw.outcome == StunEndpointOutcome.reachable) {
      return StunProbeResult(
        label: raw.label,
        host: raw.host,
        port: raw.port,
        resolvedIps: raw.resolvedIps,
        outcome: raw.outcome,
        status: PrivacyProbeStatus.pass,
        mappedIp: raw.mappedIp,
        mappedPort: raw.mappedPort,
        latencyMs: raw.latencyMs,
        summary: '国内 STUN 可达（公网参考 IP ${raw.mappedIp}）',
      );
    }
    return StunProbeResult(
      label: raw.label,
      host: raw.host,
      port: raw.port,
      resolvedIps: raw.resolvedIps,
      outcome: raw.outcome,
      status: PrivacyProbeStatus.warn,
      latencyMs: raw.latencyMs,
      summary: '国内 STUN 未返回映射 IP（${raw.summary}）',
    );
  }

  StunProbeResult _evaluateOverseasStun(
    StunProbeResult raw, {
    required String? domesticMappedIp,
    required String stunPolicy,
  }) {
    if (raw.outcome == StunEndpointOutcome.reachable) {
      final mapped = raw.mappedIp;
      if (domesticMappedIp != null &&
          mapped != null &&
          mapped == domesticMappedIp) {
        return StunProbeResult(
          label: raw.label,
          host: raw.host,
          port: raw.port,
          resolvedIps: raw.resolvedIps,
          outcome: raw.outcome,
          status: PrivacyProbeStatus.fail,
          mappedIp: mapped,
          mappedPort: raw.mappedPort,
          latencyMs: raw.latencyMs,
          summary: '检测到真实公网 IP 泄漏（海外 STUN 返回本机公网 IP $mapped）',
        );
      }
      if (stunPolicy == 'cn_direct_else_reject') {
        return StunProbeResult(
          label: raw.label,
          host: raw.host,
          port: raw.port,
          resolvedIps: raw.resolvedIps,
          outcome: raw.outcome,
          status: PrivacyProbeStatus.fail,
          mappedIp: mapped,
          mappedPort: raw.mappedPort,
          latencyMs: raw.latencyMs,
          summary: '策略为拦截海外 STUN，但仍收到响应（$mapped）',
        );
      }
      if (stunPolicy == 'direct_all') {
        return StunProbeResult(
          label: raw.label,
          host: raw.host,
          port: raw.port,
          resolvedIps: raw.resolvedIps,
          outcome: raw.outcome,
          status: PrivacyProbeStatus.warn,
          mappedIp: mapped,
          mappedPort: raw.mappedPort,
          latencyMs: raw.latencyMs,
          summary: '当前 STUN 策略为全部直连（direct_all），返回 $mapped',
        );
      }
      if (domesticMappedIp == null) {
        return StunProbeResult(
          label: raw.label,
          host: raw.host,
          port: raw.port,
          resolvedIps: raw.resolvedIps,
          outcome: raw.outcome,
          status: PrivacyProbeStatus.warn,
          mappedIp: mapped,
          mappedPort: raw.mappedPort,
          latencyMs: raw.latencyMs,
          summary: '海外 STUN 返回 $mapped（缺少国内对照 IP，请核实是否为代理出口 IP）',
        );
      }
      return StunProbeResult(
        label: raw.label,
        host: raw.host,
        port: raw.port,
        resolvedIps: raw.resolvedIps,
        outcome: raw.outcome,
        status: PrivacyProbeStatus.pass,
        mappedIp: mapped,
        mappedPort: raw.mappedPort,
        latencyMs: raw.latencyMs,
        summary: '海外 STUN 已走代理出口（$mapped，与本机 IP 不同）',
      );
    }

    if (raw.outcome == StunEndpointOutcome.blocked) {
      if (stunPolicy == 'direct_all') {
        return StunProbeResult(
          label: raw.label,
          host: raw.host,
          port: raw.port,
          resolvedIps: raw.resolvedIps,
          outcome: raw.outcome,
          status: PrivacyProbeStatus.warn,
          latencyMs: raw.latencyMs,
          summary: '海外 STUN 请求超时，但策略仍为 direct_all',
        );
      }
      return StunProbeResult(
        label: raw.label,
        host: raw.host,
        port: raw.port,
        resolvedIps: raw.resolvedIps,
        outcome: raw.outcome,
        status: PrivacyProbeStatus.pass,
        latencyMs: raw.latencyMs,
        summary: stunPolicy == 'cn_direct_else_reject'
            ? '海外 STUN 已被策略拦截，未发生 IP 泄漏'
            : '海外 STUN 请求已隔离阻断，未发现真实 IP 泄漏',
      );
    }

    if (raw.outcome == StunEndpointOutcome.dnsFailed &&
        stunPolicy == 'cn_direct_else_reject') {
      return StunProbeResult(
        label: raw.label,
        host: raw.host,
        port: raw.port,
        resolvedIps: raw.resolvedIps,
        outcome: raw.outcome,
        status: PrivacyProbeStatus.pass,
        latencyMs: raw.latencyMs,
        summary: '海外 STUN 未直连放行',
      );
    }

    return StunProbeResult(
      label: raw.label,
      host: raw.host,
      port: raw.port,
      resolvedIps: raw.resolvedIps,
      outcome: raw.outcome,
      status: PrivacyProbeStatus.warn,
      latencyMs: raw.latencyMs,
      summary: '海外 STUN 检测未完成（${raw.summary}）',
    );
  }

  Future<DnsLeakCheckResult> checkOverseasDns({
    required bool clientIpv6Enabled,
  }) async {
    final resolvedMap = <String, List<String>>{};
    var fakeIpSeen = false;
    var unexpectedIpv6 = false;
    var poisonedOrLoopback = false;
    var realPublicIpv4 = false;
    var failedCount = 0;

    for (final domain in dnsCheckDomains) {
      List<InternetAddress> addrs;
      try {
        addrs = await dnsLookup(domain);
      } catch (_) {
        failedCount++;
        resolvedMap[domain] = const [];
        continue;
      }
      if (addrs.isEmpty) {
        failedCount++;
        resolvedMap[domain] = const [];
        continue;
      }
      resolvedMap[domain] = List.unmodifiable([
        for (final addr in addrs) addr.address,
      ]);
      for (final addr in addrs) {
        if (_isLoopbackOrUnspecified(addr)) {
          poisonedOrLoopback = true;
        } else if (isMihomoFakeIpV4(addr) ||
            (clientIpv6Enabled && isMihomoFakeIpV6(addr))) {
          fakeIpSeen = true;
        } else if (!clientIpv6Enabled && _isPublicUnicastIpv6(addr)) {
          unexpectedIpv6 = true;
        } else if (addr.type == InternetAddressType.IPv4) {
          realPublicIpv4 = true;
        }
      }
    }

    if (unexpectedIpv6) {
      return DnsLeakCheckResult(
        status: PrivacyProbeStatus.fail,
        domainsChecked: List.unmodifiable(dnsCheckDomains),
        resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
        fakeIpDetected: fakeIpSeen,
        unexpectedIpv6Detected: true,
        summary: '检测到海外域名返回公网 AAAA IPv6 地址（客户端业务 IPv6 当前关闭）',
      );
    }
    if (poisonedOrLoopback) {
      return DnsLeakCheckResult(
        status: PrivacyProbeStatus.warn,
        domainsChecked: List.unmodifiable(dnsCheckDomains),
        resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
        fakeIpDetected: fakeIpSeen,
        summary: '部分海外域名解析到回环或无效地址，可能受到本地 DNS 污染或拦截',
      );
    }
    if (failedCount == dnsCheckDomains.length) {
      return DnsLeakCheckResult(
        status: PrivacyProbeStatus.warn,
        domainsChecked: List.unmodifiable(dnsCheckDomains),
        resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
        summary: '海外域名本地 DNS 探针均未能解析（可能处于离线或无路由状态）',
      );
    }
    if (fakeIpSeen && !realPublicIpv4 && failedCount == 0) {
      return DnsLeakCheckResult(
        status: PrivacyProbeStatus.pass,
        domainsChecked: List.unmodifiable(dnsCheckDomains),
        resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
        fakeIpDetected: true,
        summary: '海外域名均命中 Fake-IP 接管（198.18.0.0/15），未走本地直连 DNS',
      );
    }
    if (realPublicIpv4) {
      return DnsLeakCheckResult(
        status: PrivacyProbeStatus.warn,
        domainsChecked: List.unmodifiable(dnsCheckDomains),
        resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
        fakeIpDetected: fakeIpSeen,
        summary: '检测到海外域名直接返回真实 IP（未使用 Fake-IP 接管，请确认当前代理内核已开启）',
      );
    }
    return DnsLeakCheckResult(
      status: PrivacyProbeStatus.warn,
      domainsChecked: List.unmodifiable(dnsCheckDomains),
      resolvedIpsByDomain: Map.unmodifiable(resolvedMap),
      fakeIpDetected: fakeIpSeen,
      summary: '部分海外域名解析未完成，建议核对服务端防泄漏审计',
    );
  }

  String _buildReportSummary({
    required PrivacyProbeStatus overall,
    required StunProbeResult overseas,
    required DnsLeakCheckResult dns,
    required MyPlanPrivacyAuditReport? serverAudit,
  }) {
    if (overall == PrivacyProbeStatus.fail) {
      if (overseas.status == PrivacyProbeStatus.fail) {
        return overseas.summary;
      }
      if (dns.status == PrivacyProbeStatus.fail) {
        return dns.summary;
      }
      return '服务端隐私配置审计发现高风险项，请检查明细';
    }
    if (overall == PrivacyProbeStatus.warn) {
      if (overseas.status == PrivacyProbeStatus.warn) {
        return overseas.summary;
      }
      if (dns.status == PrivacyProbeStatus.warn) {
        return dns.summary;
      }
      if (serverAudit != null && serverAudit.overallStatus == 'warn') {
        return '云端隐私策略存在告警项，建议切回更严格的 STUN/GeoIP 策略';
      }
      return '存在告警项，建议检查明细';
    }
    return '本地 DNS 与 UDP STUN 隐私检测均通过';
  }
}

class MyPlanPrivacyProbeCache {
  MyPlanPrivacyProbeCache._();

  static final MyPlanPrivacyProbeCache instance = MyPlanPrivacyProbeCache._();

  final Map<String, LocalPrivacyProbeReport> _memory = {};

  static String _prefsKey(String scopeKey) =>
      'my_plan_privacy_probe_v1_$scopeKey';

  LocalPrivacyProbeReport? getMemory(String scopeKey) => _memory[scopeKey];

  Future<LocalPrivacyProbeReport?> load(String scopeKey) async {
    if (_memory[scopeKey] case final hit?) {
      return hit;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey(scopeKey));
      if (raw == null || raw.isEmpty) {
        return null;
      }
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        final report = LocalPrivacyProbeReport.fromJson(
          Map<String, Object?>.from(decoded),
        );
        _memory[scopeKey] = report;
        return report;
      }
    } catch (_) {
      // Best-effort persistence in constrained/test environments.
    }
    return null;
  }

  Future<void> save(String scopeKey, LocalPrivacyProbeReport report) async {
    _memory[scopeKey] = report;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefsKey(scopeKey), jsonEncode(report.toJson()));
    } catch (_) {
      // Best-effort persistence in constrained/test environments.
    }
  }

  void clearMemory() {
    _memory.clear();
  }
}
