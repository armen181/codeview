import 'package:flutter/material.dart';

import 'package:codeview/models/server.dart';

/// The symbol of a server, by its type.
IconData iconForServer(Server s) {
  if (s.temporary) return Icons.public;
  return switch (s.type) {
    ServerType.opencode => Icons.terminal_rounded,
    ServerType.dsh => Icons.smart_toy_outlined,
    ServerType.vscode => Icons.code_rounded,
    ServerType.web => Icons.public,
  };
}
