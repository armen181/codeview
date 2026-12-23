import 'package:codeview/data/settings_store.dart';
import 'package:codeview/goproxy/goproxy_client.dart';
import 'package:codeview/goproxy/goproxy_connection.dart';

/// GoProxy's own default model for opencode (go-proxy machines/actions.go).
const String kGoProxyDefaultModel = 'deepseek-v4.1-flash';

/// The model AI editing uses through GoProxy: the [current] one when GoProxy
/// serves it, else GoProxy's default, else the first offered. With no
/// list at all, [current] is kept.
String pickGoProxyModel(List<String> available, {required String current}) {
  if (available.isEmpty) return current;
  if (current.isNotEmpty && available.contains(current)) return current;
  if (available.contains(kGoProxyDefaultModel)) return kGoProxyDefaultModel;
  return available.first;
}

/// One tap "Use GoProxy for AI editing": an API user `codeview` (its usage
/// is counted separately in GoProxy's statistics) with a fresh token,
/// the proxy's model list read with that token, and Settings > AI Editing
/// switched to the GoProxy provider. Returns the chosen model.
Future<String> configureAiEditingFromGoProxy({
  required GoProxyConnection connection,
  required SettingsStore store,
  String userName = 'codeview',
}) async {
  final admin = GoProxyClient(
    adminUrl: connection.adminUrl,
    token: connection.deviceToken,
  );
  final userToken = await admin.ensureApiUserToken(userName);
  final usesGoProxy = await store.loadAiProvider() == 'goproxy';
  // The old token is dead from here on: when AI editing runs on it, the new
  // one must be there also when a step below fails.
  if (usesGoProxy && await store.loadAiEndpoint() == connection.proxyUrl) {
    await store.setAiApiKey(userToken);
  }
  final models = await GoProxyClient(
    adminUrl: connection.proxyUrl,
    token: userToken,
  ).proxyModels();
  final current = usesGoProxy ? await store.loadAiModel() : '';
  final model = pickGoProxyModel(models, current: current);
  // The provider before keeps its key for the way back.
  await store.rememberAiSetup();
  await store.setAiProvider('goproxy');
  await store.setAiEndpoint(connection.proxyUrl);
  await store.setAiApiKey(userToken);
  await store.setAiModel(model);
  await store.setAiEnabled(true);
  return model;
}
