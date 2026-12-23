import 'package:codeview/pages/page_profile.dart';
import 'package:codeview/speech/insert_script.dart';

/// `SpeechController.insert` for a chat page, on which [evaluate] runs the
/// script.
Future<bool> Function(
  String text, {
  required bool autoFocus,
  required bool autoSend,
})
viaScript(Future<bool> Function(String script) evaluate) =>
    (text, {required autoFocus, required autoSend}) => evaluate(
      buildInsertScript(
        text: text,
        keepFocus: autoFocus,
        autoSend: autoSend,
        composerSelector: kOpencodeProfile.composerSelector,
        editorHandlesInput: kOpencodeProfile.editorHandlesInput,
      ),
    );
