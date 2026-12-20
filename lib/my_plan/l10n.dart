import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';

/// Standalone localization bundle for Horizon (`lib/my_plan/`), keeping
/// upstream `arb/` and `lib/l10n/` completely clean.
abstract class MyPlanL10n {
  const MyPlanL10n();

  static const _en = _MyPlanL10nEn();
  static const _zh = _MyPlanL10nZh();
  static const _es = _MyPlanL10nEs();
  static const _fr = _MyPlanL10nFr();
  static const _ja = _MyPlanL10nJa();
  static const _ko = _MyPlanL10nKo();
  static const _ru = _MyPlanL10nRu();

  static MyPlanL10n forLocale(Locale? locale) {
    final code = locale?.languageCode.toLowerCase();
    return switch (code) {
      'zh' => _zh,
      'es' => _es,
      'fr' => _fr,
      'ja' => _ja,
      'ko' => _ko,
      'ru' => _ru,
      _ => _en,
    };
  }

  static Locale _activeLocale() {
    final tag = Intl.defaultLocale;
    if (tag != null && tag.isNotEmpty) {
      return Locale(tag.split(RegExp(r'[_-]')).first);
    }
    return const Locale('en');
  }

  static MyPlanL10n get current => forLocale(_activeLocale());

  static MyPlanL10n of(BuildContext context) {
    return forLocale(Localizations.maybeLocaleOf(context) ?? _activeLocale());
  }

  String get myPlan;
  String get trafficPlan;
  String get planNotConfigured;
  String get period;
  String get resetMonthlyFixedDay;
  String get resetUserActivationDay;
  String get resetManual;
  String get signIn;
  String get signOut;
  String get invalidServerAddress;
  String get loginFailed;
  String get sessionExpired;
  String get planLoadFailed;
  String nodeStatusSummary(Object online, Object total);
  String get nodeHealthHealthy;
  String get nodeHealthUnhealthy;
  String get clientChain;
  String get clientChainEnabled;
  String get clientChainDisabled;
  String get clientChainEntryNode;
  String get clientChainEntryPlan;
  String get clientChainExitNode;
  String get clientChainExitPlan;
  String get clientChainUnavailable;
  String get workspaceMode;
  String get workspaceModeBasic;
  String get workspaceModeAdvanced;
  String get strictDns;
  String get serverRouter;
  String get defaultEgress;
  String get routingPresets;
  String get noEdgeNodesForRouting;
  String get noPresetsAvailable;
  String get exclusivePorts;
  String get exclusivePortGlobal;
  String get exclusivePortRule;
  String get exclusivePortDirect;
  String get exclusivePortsOff;
  String get syncChangesFailed;
  String get updateSignInRequired;
  String get updateServerUnsupported;
}

extension MyPlanL10nContext on BuildContext {
  MyPlanL10n get myPlanL10n => MyPlanL10n.of(this);
}

final class _MyPlanL10nEn extends MyPlanL10n {
  const _MyPlanL10nEn();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => 'Plan';
  @override
  String get planNotConfigured => 'Not configured';
  @override
  String get period => 'Period';
  @override
  String get resetMonthlyFixedDay => 'Monthly';
  @override
  String get resetUserActivationDay => 'On activation day';
  @override
  String get resetManual => 'Manual';
  @override
  String get signIn => 'Sign in';
  @override
  String get signOut => 'Sign out';
  @override
  String get invalidServerAddress => 'Enter a valid HTTPS server address';
  @override
  String get loginFailed => 'Login failed';
  @override
  String get sessionExpired => 'Session expired. Sign in again.';
  @override
  String get planLoadFailed => 'Could not load account details';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total online';
  @override
  String get nodeHealthHealthy => 'Online';
  @override
  String get nodeHealthUnhealthy => 'Unavailable';
  @override
  String get clientChain => 'Client chain';
  @override
  String get clientChainEnabled => 'Enabled';
  @override
  String get clientChainDisabled => 'Disabled';
  @override
  String get clientChainEntryNode => 'Entry node';
  @override
  String get clientChainEntryPlan => 'Entry plan';
  @override
  String get clientChainExitNode => 'Exit node';
  @override
  String get clientChainExitPlan => 'Exit plan';
  @override
  String get clientChainUnavailable =>
      'Configure an online entry node and an exit node to enable client chain';
  @override
  String get workspaceMode => 'Workspace mode';
  @override
  String get workspaceModeBasic => 'Basic';
  @override
  String get workspaceModeAdvanced => 'Advanced';
  @override
  String get strictDns => 'Strict DNS';
  @override
  String get serverRouter => 'Server router';
  @override
  String get defaultEgress => 'Default egress';
  @override
  String get routingPresets => 'Routing presets';
  @override
  String get noEdgeNodesForRouting => 'No edge nodes available for routing';
  @override
  String get noPresetsAvailable => 'No routing presets authorized for this node';
  @override
  String get exclusivePorts => 'Exclusive ports';
  @override
  String get exclusivePortGlobal => 'Always global';
  @override
  String get exclusivePortRule => 'Always rule';
  @override
  String get exclusivePortDirect => 'Always direct';
  @override
  String get exclusivePortsOff => 'Disabled';
  @override
  String get syncChangesFailed => 'Failed to sync settings';
  @override
  String get updateSignInRequired =>
      'Sign in to Horizon before checking for updates';
  @override
  String get updateServerUnsupported =>
      'This Horizon server does not support in-app update checks yet. Please download from the web portal.';
}

final class _MyPlanL10nZh extends MyPlanL10n {
  const _MyPlanL10nZh();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => '套餐';
  @override
  String get planNotConfigured => '未配置';
  @override
  String get period => '账期';
  @override
  String get resetMonthlyFixedDay => '按月重置';
  @override
  String get resetUserActivationDay => '按账号激活日重置';
  @override
  String get resetManual => '手动重置';
  @override
  String get signIn => '登录';
  @override
  String get signOut => '退出';
  @override
  String get invalidServerAddress => '请输入有效的 HTTPS 服务器地址';
  @override
  String get loginFailed => '登录失败';
  @override
  String get sessionExpired => '登录已过期，请重新登录';
  @override
  String get planLoadFailed => '无法加载账号信息';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '在线 $online / $total';
  @override
  String get nodeHealthHealthy => '可用';
  @override
  String get nodeHealthUnhealthy => '异常';
  @override
  String get clientChain => '客户端链';
  @override
  String get clientChainEnabled => '已启用';
  @override
  String get clientChainDisabled => '已关闭';
  @override
  String get clientChainEntryNode => '前置节点';
  @override
  String get clientChainEntryPlan => '前置方案';
  @override
  String get clientChainExitNode => '出口节点';
  @override
  String get clientChainExitPlan => '出口方案';
  @override
  String get clientChainUnavailable => '需配置可用的前置与出口节点后才能启用';
  @override
  String get workspaceMode => '工作台模式';
  @override
  String get workspaceModeBasic => '简洁';
  @override
  String get workspaceModeAdvanced => '进阶';
  @override
  String get strictDns => '严格 DNS';
  @override
  String get serverRouter => '服务端分流';
  @override
  String get defaultEgress => '默认出口';
  @override
  String get routingPresets => '可用规则';
  @override
  String get noEdgeNodesForRouting => '暂无可配置的入口节点';
  @override
  String get noPresetsAvailable => '该节点暂未授权服务端规则';
  @override
  String get exclusivePorts => '专属分流端口';
  @override
  String get exclusivePortGlobal => '强制全局';
  @override
  String get exclusivePortRule => '强制规则';
  @override
  String get exclusivePortDirect => '强制直连';
  @override
  String get exclusivePortsOff => '未开启';
  @override
  String get syncChangesFailed => '同步配置失败';
  @override
  String get updateSignInRequired => '请先登录 Horizon 账号后再检查更新';
  @override
  String get updateServerUnsupported =>
      '当前 Horizon 服务端暂不支持应用内检查更新，请前往网页端下载';
}

final class _MyPlanL10nEs extends MyPlanL10n {
  const _MyPlanL10nEs();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => 'Plan';
  @override
  String get planNotConfigured => 'Sin configurar';
  @override
  String get period => 'Periodo';
  @override
  String get resetMonthlyFixedDay => 'Mensual';
  @override
  String get resetUserActivationDay => 'En el día de activación';
  @override
  String get resetManual => 'Manual';
  @override
  String get signIn => 'Iniciar sesión';
  @override
  String get signOut => 'Cerrar sesión';
  @override
  String get invalidServerAddress => 'Introduce una dirección HTTPS válida';
  @override
  String get loginFailed => 'Error de inicio de sesión';
  @override
  String get sessionExpired =>
      'La sesión ha caducado. Inicia sesión de nuevo.';
  @override
  String get planLoadFailed => 'No se pudo cargar la cuenta';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total en línea';
  @override
  String get nodeHealthHealthy => 'Disponible';
  @override
  String get nodeHealthUnhealthy => 'No disponible';
  @override
  String get clientChain => 'Cadena de cliente';
  @override
  String get clientChainEnabled => 'Activado';
  @override
  String get clientChainDisabled => 'Desactivado';
  @override
  String get clientChainEntryNode => 'Nodo de entrada';
  @override
  String get clientChainEntryPlan => 'Plan de entrada';
  @override
  String get clientChainExitNode => 'Nodo de salida';
  @override
  String get clientChainExitPlan => 'Plan de salida';
  @override
  String get clientChainUnavailable =>
      'Configura un nodo de entrada y otro de salida disponibles';
  @override
  String get workspaceMode => 'Modo de espacio';
  @override
  String get workspaceModeBasic => 'Básico';
  @override
  String get workspaceModeAdvanced => 'Avanzado';
  @override
  String get strictDns => 'DNS estricto';
  @override
  String get serverRouter => 'Enrutador del servidor';
  @override
  String get defaultEgress => 'Salida predeterminada';
  @override
  String get routingPresets => 'Reglas disponibles';
  @override
  String get noEdgeNodesForRouting => 'No hay nodos de entrada configurables';
  @override
  String get noPresetsAvailable => 'Sin reglas autorizadas para este nodo';
  @override
  String get exclusivePorts => 'Puertos dedicados';
  @override
  String get exclusivePortGlobal => 'Siempre global';
  @override
  String get exclusivePortRule => 'Siempre reglas';
  @override
  String get exclusivePortDirect => 'Siempre directo';
  @override
  String get exclusivePortsOff => 'Desactivado';
  @override
  String get syncChangesFailed => 'Error al sincronizar la configuración';
  @override
  String get updateSignInRequired =>
      'Inicia sesión en Horizon antes de buscar actualizaciones';
  @override
  String get updateServerUnsupported =>
      'Este servidor Horizon aún no admite comprobar actualizaciones desde la app. Descárgala desde el portal web.';
}

final class _MyPlanL10nFr extends MyPlanL10n {
  const _MyPlanL10nFr();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => 'Forfait';
  @override
  String get planNotConfigured => 'Non configuré';
  @override
  String get period => 'Période';
  @override
  String get resetMonthlyFixedDay => 'Mensuel';
  @override
  String get resetUserActivationDay => 'À la date d’activation';
  @override
  String get resetManual => 'Manuel';
  @override
  String get signIn => 'Se connecter';
  @override
  String get signOut => 'Se déconnecter';
  @override
  String get invalidServerAddress => 'Saisissez une adresse HTTPS valide';
  @override
  String get loginFailed => 'Échec de connexion';
  @override
  String get sessionExpired => 'La session a expiré. Reconnectez-vous.';
  @override
  String get planLoadFailed => 'Impossible de charger le compte';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total en ligne';
  @override
  String get nodeHealthHealthy => 'Disponible';
  @override
  String get nodeHealthUnhealthy => 'Indisponible';
  @override
  String get clientChain => 'Chaîne client';
  @override
  String get clientChainEnabled => 'Activé';
  @override
  String get clientChainDisabled => 'Désactivé';
  @override
  String get clientChainEntryNode => 'Nœud d’entrée';
  @override
  String get clientChainEntryPlan => 'Forfait d’entrée';
  @override
  String get clientChainExitNode => 'Nœud de sortie';
  @override
  String get clientChainExitPlan => 'Forfait de sortie';
  @override
  String get clientChainUnavailable =>
      'Configurez un nœud d’entrée et de sortie disponible';
  @override
  String get workspaceMode => 'Mode d’espace';
  @override
  String get workspaceModeBasic => 'Simple';
  @override
  String get workspaceModeAdvanced => 'Avancé';
  @override
  String get strictDns => 'DNS strict';
  @override
  String get serverRouter => 'Routeur serveur';
  @override
  String get defaultEgress => 'Sortie par défaut';
  @override
  String get routingPresets => 'Règles disponibles';
  @override
  String get noEdgeNodesForRouting => 'Aucun nœud d’entrée configurable';
  @override
  String get noPresetsAvailable => 'Aucune règle autorisée pour ce nœud';
  @override
  String get exclusivePorts => 'Ports dédiés';
  @override
  String get exclusivePortGlobal => 'Toujours global';
  @override
  String get exclusivePortRule => 'Toujours règles';
  @override
  String get exclusivePortDirect => 'Toujours direct';
  @override
  String get exclusivePortsOff => 'Désactivé';
  @override
  String get syncChangesFailed => 'Échec de la synchronisation';
  @override
  String get updateSignInRequired =>
      'Connectez-vous à Horizon avant de rechercher des mises à jour';
  @override
  String get updateServerUnsupported =>
      'Ce serveur Horizon ne prend pas encore en charge la vérification des mises à jour dans l’application. Téléchargez depuis le portail web.';
}

final class _MyPlanL10nJa extends MyPlanL10n {
  const _MyPlanL10nJa();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => 'プラン';
  @override
  String get planNotConfigured => '未設定';
  @override
  String get period => '期間';
  @override
  String get resetMonthlyFixedDay => '毎月リセット';
  @override
  String get resetUserActivationDay => 'アカウント有効化日にリセット';
  @override
  String get resetManual => '手動リセット';
  @override
  String get signIn => 'ログイン';
  @override
  String get signOut => 'ログアウト';
  @override
  String get invalidServerAddress => '有効な HTTPS サーバーアドレスを入力してください';
  @override
  String get loginFailed => 'ログインに失敗しました';
  @override
  String get sessionExpired =>
      'セッションの有効期限が切れました。再度ログインしてください。';
  @override
  String get planLoadFailed => 'アカウント情報を読み込めませんでした';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total オンライン';
  @override
  String get nodeHealthHealthy => '利用可能';
  @override
  String get nodeHealthUnhealthy => '利用不可';
  @override
  String get clientChain => 'クライアントチェーン';
  @override
  String get clientChainEnabled => '有効';
  @override
  String get clientChainDisabled => '無効';
  @override
  String get clientChainEntryNode => '中継ノード';
  @override
  String get clientChainEntryPlan => '中継プラン';
  @override
  String get clientChainExitNode => '出口ノード';
  @override
  String get clientChainExitPlan => '出口プラン';
  @override
  String get clientChainUnavailable => '有効にするには中継ノードと出口ノードを設定してください';
  @override
  String get workspaceMode => 'ワークスペースモード';
  @override
  String get workspaceModeBasic => 'シンプル';
  @override
  String get workspaceModeAdvanced => '詳細';
  @override
  String get strictDns => '厳格な DNS';
  @override
  String get serverRouter => 'サーバールーター';
  @override
  String get defaultEgress => 'デフォルト出口';
  @override
  String get routingPresets => '利用可能なルール';
  @override
  String get noEdgeNodesForRouting => '設定可能な入口ノードがありません';
  @override
  String get noPresetsAvailable => 'このノードに許可されたルールはありません';
  @override
  String get exclusivePorts => '専用ポート';
  @override
  String get exclusivePortGlobal => '常にグローバル';
  @override
  String get exclusivePortRule => '常にルール';
  @override
  String get exclusivePortDirect => '常に直接';
  @override
  String get exclusivePortsOff => '無効';
  @override
  String get syncChangesFailed => '設定の同期に失敗しました';
  @override
  String get updateSignInRequired => '更新を確認する前に Horizon にログインしてください';
  @override
  String get updateServerUnsupported =>
      'この Horizon サーバーはアプリ内の更新チェックに対応していません。Web ポータルからダウンロードしてください。';
}

final class _MyPlanL10nKo extends MyPlanL10n {
  const _MyPlanL10nKo();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => '요금제';
  @override
  String get planNotConfigured => '설정되지 않음';
  @override
  String get period => '기간';
  @override
  String get resetMonthlyFixedDay => '매월 초기화';
  @override
  String get resetUserActivationDay => '계정 활성화일에 초기화';
  @override
  String get resetManual => '수동 초기화';
  @override
  String get signIn => '로그인';
  @override
  String get signOut => '로그아웃';
  @override
  String get invalidServerAddress => '유효한 HTTPS 서버 주소를 입력하세요';
  @override
  String get loginFailed => '로그인 실패';
  @override
  String get sessionExpired => '세션이 만료되었습니다. 다시 로그인하세요.';
  @override
  String get planLoadFailed => '계정 정보를 불러오지 못했습니다';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total 온라인';
  @override
  String get nodeHealthHealthy => '사용 가능';
  @override
  String get nodeHealthUnhealthy => '사용 불가';
  @override
  String get clientChain => '클라이언트 체인';
  @override
  String get clientChainEnabled => '사용';
  @override
  String get clientChainDisabled => '사용 안 함';
  @override
  String get clientChainEntryNode => '진입 노드';
  @override
  String get clientChainEntryPlan => '진입 플랜';
  @override
  String get clientChainExitNode => '출구 노드';
  @override
  String get clientChainExitPlan => '출구 플랜';
  @override
  String get clientChainUnavailable => '활성화하려면 진입 노드와 출구 노드를 설정하세요';
  @override
  String get workspaceMode => '작업 공간 모드';
  @override
  String get workspaceModeBasic => '기본';
  @override
  String get workspaceModeAdvanced => '고급';
  @override
  String get strictDns => '엄격한 DNS';
  @override
  String get serverRouter => '서버 라우터';
  @override
  String get defaultEgress => '기본 출구';
  @override
  String get routingPresets => '사용 가능한 규칙';
  @override
  String get noEdgeNodesForRouting => '구성할 수 있는 진입 노드가 없습니다';
  @override
  String get noPresetsAvailable => '이 노드에 허용된 규칙이 없습니다';
  @override
  String get exclusivePorts => '전용 포트';
  @override
  String get exclusivePortGlobal => '항상 글로벌';
  @override
  String get exclusivePortRule => '항상 규칙';
  @override
  String get exclusivePortDirect => '항상 직접 연결';
  @override
  String get exclusivePortsOff => '비활성화됨';
  @override
  String get syncChangesFailed => '설정 동기화에 실패했습니다';
  @override
  String get updateSignInRequired => '업데이트를 확인하기 전에 Horizon에 로그인하세요';
  @override
  String get updateServerUnsupported =>
      '이 Horizon 서버는 아직 앱 내 업데이트 확인을 지원하지 않습니다. 웹 포털에서 다운로드하세요.';
}

final class _MyPlanL10nRu extends MyPlanL10n {
  const _MyPlanL10nRu();

  @override
  String get myPlan => 'Horizon';
  @override
  String get trafficPlan => 'Тариф';
  @override
  String get planNotConfigured => 'Не настроен';
  @override
  String get period => 'Период';
  @override
  String get resetMonthlyFixedDay => 'Ежемесячно';
  @override
  String get resetUserActivationDay => 'В день активации аккаунта';
  @override
  String get resetManual => 'Вручную';
  @override
  String get signIn => 'Войти';
  @override
  String get signOut => 'Выйти';
  @override
  String get invalidServerAddress => 'Введите корректный HTTPS-адрес сервера';
  @override
  String get loginFailed => 'Не удалось войти';
  @override
  String get sessionExpired => 'Срок действия сеанса истёк. Войдите снова.';
  @override
  String get planLoadFailed => 'Не удалось загрузить данные аккаунта';
  @override
  String nodeStatusSummary(Object online, Object total) =>
      '$online / $total в сети';
  @override
  String get nodeHealthHealthy => 'Доступен';
  @override
  String get nodeHealthUnhealthy => 'Недоступен';
  @override
  String get clientChain => 'Цепочка клиента';
  @override
  String get clientChainEnabled => 'Включена';
  @override
  String get clientChainDisabled => 'Выключена';
  @override
  String get clientChainEntryNode => 'Входной узел';
  @override
  String get clientChainEntryPlan => 'План входа';
  @override
  String get clientChainExitNode => 'Выходной узел';
  @override
  String get clientChainExitPlan => 'План выхода';
  @override
  String get clientChainUnavailable =>
      'Настройте доступные входной и выходной узлы';
  @override
  String get workspaceMode => 'Режим панели';
  @override
  String get workspaceModeBasic => 'Базовый';
  @override
  String get workspaceModeAdvanced => 'Расширенный';
  @override
  String get strictDns => 'Строгий DNS';
  @override
  String get serverRouter => 'Маршруты сервера';
  @override
  String get defaultEgress => 'Выход по умолчанию';
  @override
  String get routingPresets => 'Доступные правила';
  @override
  String get noEdgeNodesForRouting => 'Нет настраиваемых входных узлов';
  @override
  String get noPresetsAvailable => 'Для этого узла нет разрешённых правил';
  @override
  String get exclusivePorts => 'Выделенные порты';
  @override
  String get exclusivePortGlobal => 'Всегда глобально';
  @override
  String get exclusivePortRule => 'Всегда по правилам';
  @override
  String get exclusivePortDirect => 'Всегда напрямую';
  @override
  String get exclusivePortsOff => 'Выключено';
  @override
  String get syncChangesFailed => 'Не удалось синхронизировать настройки';
  @override
  String get updateSignInRequired =>
      'Войдите в Horizon перед проверкой обновлений';
  @override
  String get updateServerUnsupported =>
      'Этот сервер Horizon пока не поддерживает проверку обновлений в приложении. Скачайте с веб-портала.';
}
