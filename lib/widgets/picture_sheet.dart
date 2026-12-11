import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../l10n/strings.dart';
import '../services/pictures.dart';
import '../theme/tokens.dart';
import 'ds.dart';

/// The one way to add, change or remove a picture: a club, team or
/// tournament logo, a sponsor's logo or a person's photo. Take a photo or
/// choose one; it is made small (512 px at most) and shows everywhere
/// [Avatar] shows that thing.
Future<void> changePicture(BuildContext context, PicRef pic) async {
  final has = Pictures.instance.has(pic);
  final src = await showAppSheet<Object>(
    context,
    SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.l, 0, Sp.l, Sp.l),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(context.tr(pic.kind.isLogo ? 'pic_logo' : 'pic_photo'), style: T.h2),
          const SizedBox(height: Sp.s),
          ListGroup(children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: Text(context.tr('pic_take')),
              onTap: () => Navigator.pop(context, ImageSource.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.tr('pic_choose')),
              onTap: () => Navigator.pop(context, ImageSource.gallery),
            ),
            if (has)
              ListTile(
                leading: const Icon(Icons.delete_outline, color: C.danger),
                title: Text(context.tr('pic_remove'), style: const TextStyle(color: C.danger)),
                onTap: () => Navigator.pop(context, 'remove'),
              ),
          ]),
        ]),
      ),
    ),
  );
  if (src == 'remove') return Pictures.instance.remove(pic);
  if (src is! ImageSource) return;
  try {
    final f = await ImagePicker().pickImage(
      source: src,
      maxWidth: Pictures.maxSide,
      maxHeight: Pictures.maxSide,
      imageQuality: 82,
      preferredCameraDevice: pic.kind.isLogo ? CameraDevice.rear : CameraDevice.front,
    );
    if (f == null) return;
    await Pictures.instance.save(pic, await f.readAsBytes());
  } catch (_) {
    if (context.mounted) toast(context, context.tr('pic_failed'));
  }
}

/// A big avatar at the top of a profile or detail screen. When [canEdit],
/// tapping it changes the picture; a small camera badge says so.
class EditableAvatar extends StatelessWidget {
  final String text;
  final PicRef pic;
  final double size;
  final bool canEdit;
  final Color bg, fg;
  const EditableAvatar(this.text,
      {super.key, required this.pic, this.size = 72, this.canEdit = true, this.bg = C.g100, this.fg = C.g700});

  @override
  Widget build(BuildContext context) {
    final avatar = Avatar(text, pic: pic, size: size, bg: bg, fg: fg);
    if (!canEdit) return avatar;
    final badge = size * 0.34;
    return Semantics(
      button: true,
      label: context.tr(pic.kind.isLogo ? 'pic_logo' : 'pic_photo'),
      child: InkResponse(
        onTap: () => changePicture(context, pic),
        radius: size / 2 + 4,
        child: SizedBox(
          width: size,
          height: size,
          child: Stack(clipBehavior: Clip.none, children: [
            avatar,
            Positioned(
              right: -2,
              bottom: -2,
              child: Container(
                width: badge,
                height: badge,
                decoration: BoxDecoration(
                  color: C.g700,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Icon(Icons.photo_camera, size: badge * 0.55, color: Colors.white),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
