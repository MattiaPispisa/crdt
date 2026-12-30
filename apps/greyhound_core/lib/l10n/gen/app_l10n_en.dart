// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppL10nEn extends AppL10n {
  AppL10nEn([String locale = 'en']) : super(locale);

  @override
  String get settings => 'Settings';

  @override
  String get appearance => 'Appearance';

  @override
  String get language => 'Language';

  @override
  String get editorSection => 'Editor';

  @override
  String get links => 'Links';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get themeSystem => 'System';

  @override
  String get languageSystem => 'System';

  @override
  String get lineNumbers => 'Line numbers';

  @override
  String get lineNumbersSubtitle => 'Show a number next to each line';

  @override
  String get wordWrap => 'Word wrap';

  @override
  String get wordWrapSubtitle =>
      'Wrap long lines instead of scrolling sideways';

  @override
  String get othersCursors => 'Other people’s cursors';

  @override
  String get othersCursorsSubtitle =>
      'Show where the others are in the document';

  @override
  String get markdownPreview => 'Sample document';

  @override
  String get markdownPreviewSubtitle =>
      'Show a sample document while the room is empty';

  @override
  String get viewChangelog => 'What’s new';

  @override
  String get viewLicenses => 'View licenses';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Powered by crdt_lf · created by ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'App source';

  @override
  String get linkDocs => 'crdt_lf docs';

  @override
  String get linkPrivacy => 'Privacy policy';

  @override
  String get yourName => 'Your name';

  @override
  String get createRoom => 'Create a new room';

  @override
  String get join => 'Join';

  @override
  String get roomId => 'Room ID';

  @override
  String get recentlyOpened => 'Recently opened';

  @override
  String colorOption(int index, int count) {
    return 'Color $index of $count';
  }

  @override
  String get chooseColor => 'Choose your own color';

  @override
  String get colorDialogTitle => 'Your color';

  @override
  String get relativeJustNow => 'just now';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count min ago',
      one: '1 min ago',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count h ago',
      one: '1 h ago',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'yesterday';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days ago',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Room $roomId';
  }

  @override
  String get copyRoomId => 'Copy room ID';

  @override
  String get roomIdCopied => 'Room ID copied';

  @override
  String get viewModeEdit => 'Edit';

  @override
  String get viewModeSplit => 'Split';

  @override
  String get viewModeView => 'Preview';

  @override
  String get changelog => 'What’s new';

  @override
  String get changelogLoadError => 'Could not load the list of changes.';

  @override
  String get statusConnected => 'Connected';

  @override
  String get statusConnecting => 'Connecting…';

  @override
  String get statusReconnecting => 'Reconnecting…';

  @override
  String get statusDisconnected => 'Disconnected';

  @override
  String get statusError => 'Connection error';

  @override
  String get statusUnsupported => 'Update required';

  @override
  String get anonymousUser => 'Anonymous';

  @override
  String get exportDocument => 'Export document';

  @override
  String exportAs(String format) {
    return 'Export as $format';
  }

  @override
  String get exportFileName => 'File name';

  @override
  String exportSaved(String fileName) {
    return 'Saved $fileName';
  }

  @override
  String exportFailed(String error) {
    return 'Export failed: $error';
  }

  @override
  String get cancel => 'Cancel';

  @override
  String get save => 'Save';

  @override
  String get shortcutUndo => 'Undo';

  @override
  String get shortcutRedo => 'Redo';

  @override
  String get shortcutBold => 'Bold';

  @override
  String get shortcutItalic => 'Italic';

  @override
  String get shortcutStrikethrough => 'Strikethrough';

  @override
  String get shortcutInlineCode => 'Inline code';

  @override
  String get shortcutHeading1 => 'Heading 1';

  @override
  String get shortcutHeading2 => 'Heading 2';

  @override
  String get shortcutHeading3 => 'Heading 3';

  @override
  String get shortcutQuote => 'Quote';

  @override
  String get shortcutBulletList => 'Bullet list';

  @override
  String get shortcutLink => 'Link';

  @override
  String get shortcutImage => 'Image';

  @override
  String get historyTitle => 'Version history';

  @override
  String historyChange(int current, int total) {
    return 'Change $current of $total';
  }

  @override
  String get historyInitial => 'Initial state';

  @override
  String get historyYou => 'You';

  @override
  String get historyPrevious => 'Previous change';

  @override
  String get historyNext => 'Next change';

  @override
  String get historyEmpty => 'No changes yet';

  @override
  String get seeAllRooms => 'See all';

  @override
  String get roomsTitle => 'Your rooms';

  @override
  String get noRooms => 'No rooms on this device';

  @override
  String deleteRoom(String roomId) {
    return 'Delete room $roomId';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return 'Delete room $roomId?';
  }

  @override
  String get delete => 'Delete';

  @override
  String get deleteRoomPending =>
      'Deletion pending: close this room in your other tabs';

  @override
  String deleteRoomFailed(String roomId) {
    return 'Could not delete room $roomId';
  }

  @override
  String get create => 'Create';

  @override
  String get password => 'Password';

  @override
  String passwordMinLength(int count) {
    return 'At least $count characters';
  }

  @override
  String get passwordNote =>
      'Anyone who knows it can join the room. It is saved on this device without encryption.';

  @override
  String get enterPasswordTitle => 'Enter the room password';

  @override
  String get enterPasswordNote =>
      'Enter the password you were given. If nobody is in the room now, the password you enter becomes the room password.';

  @override
  String get roomIdOrInvite => 'Room ID or invite link';

  @override
  String get inviteInvalid => 'This is not a valid invite link';

  @override
  String get copyInvite => 'Copy invite link';

  @override
  String get inviteCopied => 'Invite link copied. It contains the password.';

  @override
  String get otherPasswordTitle => 'Which password do you want to use?';

  @override
  String get otherPasswordNote =>
      'The invite link has a different password from the one saved on this device. If you use it and it works, it replaces the saved one.';

  @override
  String get keepSavedPassword => 'Keep the saved password';

  @override
  String get useInvitePassword => 'Use the one in the link';

  @override
  String get roomPasswordRefused =>
      'This is not the password the room is using now. You or someone else may have mistyped it, or a stranger may have joined first with a different one. You can keep writing: your changes stay on this device. After too many attempts, you have to wait a minute.';

  @override
  String get roomFull =>
      'The room is full. The app keeps trying to join, and your changes stay on this device.';

  @override
  String get roomReplaced =>
      'This room is now open in another tab of this browser. This tab is read-only.';

  @override
  String get tryAgain => 'Try again';

  @override
  String get changePassword => 'Use another password';

  @override
  String get useHere => 'Use here';

  @override
  String aboutApp(String appName) {
    return 'What is $appName?';
  }

  @override
  String get errorReports => 'Error reports';

  @override
  String get errorReportsSubtitle =>
      'Tell the developer when something goes wrong, without documents, passwords, names or room IDs';

  @override
  String get errorReportsQuestion => 'Help fix problems?';

  @override
  String get errorReportsExplanation =>
      'When something goes wrong, the app can send the developer a report with the error, the app version and the system or browser you use. It never contains your documents, passwords, names or room IDs.';

  @override
  String get errorReportsAccept => 'Send reports';

  @override
  String get errorReportsRefuse => 'No, thanks';
}
