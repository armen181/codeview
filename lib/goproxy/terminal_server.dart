import 'package:codeview/models/server.dart';

/// Prefix of the ids of the terminals in codeview's server list.
const String _prefix = 'goproxy-terminal-';

/// Stable codeview id of the terminal of GoProxy PC [machineId]: one each.
String terminalServerId(String machineId) => '$_prefix$machineId';

/// The GoProxy PC a terminal of the list belongs to.
String terminalMachineIdOf(Server server) =>
    server.id.startsWith(_prefix) ? server.id.substring(_prefix.length) : '';

/// The terminal of a Remote PC as a server. Its address is GoProxy's, the
/// same for every PC: only the id says which PC it is.
Server terminalServer({
  required String machineId,
  required String pcName,
  required String adminUrl,
}) => Server(
  id: terminalServerId(machineId),
  name: '$pcName · Terminal',
  url: adminUrl,
  type: ServerType.terminal,
);
