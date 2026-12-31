import 'package:snippet/chat/message_items.dart' show MessageUpload;

/// What the service answers for a stored file: its path and its own name.
MessageUpload uploadedAt(String path) =>
    (path: path, ref: 'upload:${path.split('/').last}');
