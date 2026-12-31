import 'package:snippet/chat/item_reader.dart' show messageItemTitle;
import 'package:snippet/chat/message_items.dart'
    show MessageItem, MessageUpload;
import 'package:snippet/composer/composer_attachments.dart';
import 'package:snippet/drafts.dart';

/// What the service answers for a stored file: its path and its own name.
MessageUpload uploadedAt(String path) =>
    (path: path, ref: 'upload:${path.split('/').last}');

extension TakenBackItem on ComposerAttachmentController {
  /// An agent's note, artifact or canvas, which only reaches the message box
  /// with a waiting message that is edited.
  void addItem(MessageItem item) => restore([
        DraftAttachment(
            name: messageItemTitle(item),
            itemId: item.id,
            attach: item.attach,
            item: item.toJson())
      ]);
}
