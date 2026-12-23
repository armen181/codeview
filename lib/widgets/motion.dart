import 'package:flutter/widgets.dart';

/// [duration], or none at all with Android's "Remove animations".
Duration motion(BuildContext context, Duration duration) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : duration;
