import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_l10n_de.dart';
import 'app_l10n_en.dart';
import 'app_l10n_es.dart';
import 'app_l10n_fr.dart';
import 'app_l10n_it.dart';
import 'app_l10n_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppL10n
/// returned by `AppL10n.of(context)`.
///
/// Applications need to include `AppL10n.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'gen/app_l10n.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppL10n.localizationsDelegates,
///   supportedLocales: AppL10n.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppL10n.supportedLocales
/// property.
abstract class AppL10n {
  AppL10n(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppL10n of(BuildContext context) {
    return Localizations.of<AppL10n>(context, AppL10n)!;
  }

  static const LocalizationsDelegate<AppL10n> delegate = _AppL10nDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('it'),
    Locale('pt'),
  ];

  /// Title of the settings page, and the footer entry to it.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Settings section holding the theme mode.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get appearance;

  /// Settings section holding the language picker.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get language;

  /// Settings section holding the editor view options.
  ///
  /// In en, this message translates to:
  /// **'Editor'**
  String get editorSection;

  /// Settings section holding the project links.
  ///
  /// In en, this message translates to:
  /// **'Links'**
  String get links;

  /// Theme mode: always the light palette.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// Theme mode: always the dark palette.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// Theme mode: follow the device setting.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// Language choice: follow the device language.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get languageSystem;

  /// Editor option: draw a numbered gutter.
  ///
  /// In en, this message translates to:
  /// **'Line numbers'**
  String get lineNumbers;

  /// Subtitle of the line numbers option.
  ///
  /// In en, this message translates to:
  /// **'Show a number next to each line'**
  String get lineNumbersSubtitle;

  /// Editor option: wrap long lines.
  ///
  /// In en, this message translates to:
  /// **'Word wrap'**
  String get wordWrap;

  /// Subtitle of the word wrap option.
  ///
  /// In en, this message translates to:
  /// **'Wrap long lines instead of scrolling sideways'**
  String get wordWrapSubtitle;

  /// Editor option: show the cursors of the other people.
  ///
  /// In en, this message translates to:
  /// **'Other people’s cursors'**
  String get othersCursors;

  /// Subtitle of the other people’s cursors option.
  ///
  /// In en, this message translates to:
  /// **'Show where the others are in the document'**
  String get othersCursorsSubtitle;

  /// Editor option: show the sample document in an empty room.
  ///
  /// In en, this message translates to:
  /// **'Sample document'**
  String get markdownPreview;

  /// Subtitle of the sample document option.
  ///
  /// In en, this message translates to:
  /// **'Show a sample document while the room is empty'**
  String get markdownPreviewSubtitle;

  /// Button opening the page titled `changelog`.
  ///
  /// In en, this message translates to:
  /// **'What’s new'**
  String get viewChangelog;

  /// Button opening the open-source licenses page.
  ///
  /// In en, this message translates to:
  /// **'View licenses'**
  String get viewLicenses;

  /// Placeholder shown while the app version is still loading.
  ///
  /// In en, this message translates to:
  /// **'—'**
  String get versionUnknown;

  /// Credit line, up to the author's name, which follows it as a link.
  ///
  /// In en, this message translates to:
  /// **'Powered by crdt_lf · created by '**
  String get creditPrefix;

  /// Link to the monorepo on GitHub.
  ///
  /// In en, this message translates to:
  /// **'GitHub'**
  String get linkRepo;

  /// Link to this app's own source folder.
  ///
  /// In en, this message translates to:
  /// **'App source'**
  String get linkAppSource;

  /// Link to the crdt_lf documentation site.
  ///
  /// In en, this message translates to:
  /// **'crdt_lf docs'**
  String get linkDocs;

  /// Link to the privacy policy of the app.
  ///
  /// In en, this message translates to:
  /// **'Privacy policy'**
  String get linkPrivacy;

  /// Home screen field for the name shown to the other people in a room.
  ///
  /// In en, this message translates to:
  /// **'Your name'**
  String get yourName;

  /// Home screen button opening a brand new room.
  ///
  /// In en, this message translates to:
  /// **'Create a new room'**
  String get createRoom;

  /// Home screen button entering the room whose id is typed. It also confirms the password, in the page asking for it and in the dialog of `changePassword`.
  ///
  /// In en, this message translates to:
  /// **'Join'**
  String get join;

  /// Home screen field for the id of the room to join.
  ///
  /// In en, this message translates to:
  /// **'Room ID'**
  String get roomId;

  /// Header of the recently opened rooms list.
  ///
  /// In en, this message translates to:
  /// **'Recently opened'**
  String get recentlyOpened;

  /// Label of a palette color of the home screen.
  ///
  /// In en, this message translates to:
  /// **'Color {index} of {count}'**
  String colorOption(int index, int count);

  /// Home screen entry opening the free color choice.
  ///
  /// In en, this message translates to:
  /// **'Choose your own color'**
  String get chooseColor;

  /// Title of the free color dialog.
  ///
  /// In en, this message translates to:
  /// **'Your color'**
  String get colorDialogTitle;

  /// A room opened less than a minute ago.
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get relativeJustNow;

  /// How many minutes ago a room was opened.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 min ago} other{{count} min ago}}'**
  String relativeMinutesAgo(int count);

  /// How many hours ago a room was opened.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 h ago} other{{count} h ago}}'**
  String relativeHoursAgo(int count);

  /// A room opened one day ago.
  ///
  /// In en, this message translates to:
  /// **'yesterday'**
  String get relativeYesterday;

  /// How many days ago a room was opened. Only ever 2 to 6 days: one day reads as yesterday, and a week or more shows the date.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{{count} days ago}}'**
  String relativeDaysAgo(int count);

  /// Editor app bar title.
  ///
  /// In en, this message translates to:
  /// **'Room {roomId}'**
  String roomTitle(String roomId);

  /// Tooltip of the editor button copying the room id.
  ///
  /// In en, this message translates to:
  /// **'Copy room ID'**
  String get copyRoomId;

  /// Confirmation shown after the room id was copied.
  ///
  /// In en, this message translates to:
  /// **'Room ID copied'**
  String get roomIdCopied;

  /// Editor layout: the source only.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get viewModeEdit;

  /// Editor layout: source and preview side by side.
  ///
  /// In en, this message translates to:
  /// **'Split'**
  String get viewModeSplit;

  /// Editor layout: the preview only.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get viewModeView;

  /// Title of the page listing the changes in each version of the app.
  ///
  /// In en, this message translates to:
  /// **'What’s new'**
  String get changelog;

  /// Shown on that page when the bundled list of changes cannot be read.
  ///
  /// In en, this message translates to:
  /// **'Could not load the list of changes.'**
  String get changelogLoadError;

  /// The room is connected and in sync.
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get statusConnected;

  /// The first connection is being opened.
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get statusConnecting;

  /// The connection dropped and is being opened again.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting…'**
  String get statusReconnecting;

  /// There is no connection.
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get statusDisconnected;

  /// The connection failed.
  ///
  /// In en, this message translates to:
  /// **'Connection error'**
  String get statusError;

  /// The other side refused this app build: it is too old to read what the room holds, or it speaks another protocol version. Reconnecting cannot fix it.
  ///
  /// In en, this message translates to:
  /// **'Update required'**
  String get statusUnsupported;

  /// The name shown instead of the one a person has not chosen, in the status bar and on the cursor.
  ///
  /// In en, this message translates to:
  /// **'Anonymous'**
  String get anonymousUser;

  /// Tooltip of the export button in the editor app bar.
  ///
  /// In en, this message translates to:
  /// **'Export document'**
  String get exportDocument;

  /// Title of the export dialog.
  ///
  /// In en, this message translates to:
  /// **'Export as {format}'**
  String exportAs(String format);

  /// Export dialog field for the name to save the file under.
  ///
  /// In en, this message translates to:
  /// **'File name'**
  String get exportFileName;

  /// Confirmation shown after a file was saved.
  ///
  /// In en, this message translates to:
  /// **'Saved {fileName}'**
  String exportSaved(String fileName);

  /// Shown when rendering or saving the file threw.
  ///
  /// In en, this message translates to:
  /// **'Export failed: {error}'**
  String exportFailed(String error);

  /// Dismisses a dialog without doing anything.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// Confirms a dialog.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Editor toolbar: take back the last edit.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get shortcutUndo;

  /// Editor toolbar: write back the edit that was taken away.
  ///
  /// In en, this message translates to:
  /// **'Redo'**
  String get shortcutRedo;

  /// Editor toolbar: bold the selection.
  ///
  /// In en, this message translates to:
  /// **'Bold'**
  String get shortcutBold;

  /// Editor toolbar: italicize the selection.
  ///
  /// In en, this message translates to:
  /// **'Italic'**
  String get shortcutItalic;

  /// Editor toolbar: strike the selection through.
  ///
  /// In en, this message translates to:
  /// **'Strikethrough'**
  String get shortcutStrikethrough;

  /// Editor toolbar: mark the selection as code.
  ///
  /// In en, this message translates to:
  /// **'Inline code'**
  String get shortcutInlineCode;

  /// Editor toolbar: turn the line into a top-level heading.
  ///
  /// In en, this message translates to:
  /// **'Heading 1'**
  String get shortcutHeading1;

  /// Editor toolbar: turn the line into a second-level heading.
  ///
  /// In en, this message translates to:
  /// **'Heading 2'**
  String get shortcutHeading2;

  /// Editor toolbar: turn the line into a third-level heading.
  ///
  /// In en, this message translates to:
  /// **'Heading 3'**
  String get shortcutHeading3;

  /// Editor toolbar: turn the line into a block quote.
  ///
  /// In en, this message translates to:
  /// **'Quote'**
  String get shortcutQuote;

  /// Editor toolbar: turn the line into a list item.
  ///
  /// In en, this message translates to:
  /// **'Bullet list'**
  String get shortcutBulletList;

  /// Editor toolbar: wrap the selection in a link.
  ///
  /// In en, this message translates to:
  /// **'Link'**
  String get shortcutLink;

  /// Editor toolbar: wrap the selection in an image.
  ///
  /// In en, this message translates to:
  /// **'Image'**
  String get shortcutImage;

  /// Title of the history page, and tooltip of the editor button opening it.
  ///
  /// In en, this message translates to:
  /// **'Version history'**
  String get historyTitle;

  /// History page: the position of the cursor in the list of changes.
  ///
  /// In en, this message translates to:
  /// **'Change {current} of {total}'**
  String historyChange(int current, int total);

  /// History page: the cursor is before the first change.
  ///
  /// In en, this message translates to:
  /// **'Initial state'**
  String get historyInitial;

  /// History page: the change was made by this device.
  ///
  /// In en, this message translates to:
  /// **'You'**
  String get historyYou;

  /// History page: tooltip of the button to the previous change.
  ///
  /// In en, this message translates to:
  /// **'Previous change'**
  String get historyPrevious;

  /// History page: tooltip of the button to the next change.
  ///
  /// In en, this message translates to:
  /// **'Next change'**
  String get historyNext;

  /// History page: the document has no change to browse.
  ///
  /// In en, this message translates to:
  /// **'No changes yet'**
  String get historyEmpty;

  /// Home screen button opening the list of all the rooms.
  ///
  /// In en, this message translates to:
  /// **'See all'**
  String get seeAllRooms;

  /// Title of the page listing all the rooms.
  ///
  /// In en, this message translates to:
  /// **'Your rooms'**
  String get roomsTitle;

  /// The rooms page has nothing to list.
  ///
  /// In en, this message translates to:
  /// **'No rooms on this device'**
  String get noRooms;

  /// Tooltip of the button deleting a room.
  ///
  /// In en, this message translates to:
  /// **'Delete room {roomId}'**
  String deleteRoom(String roomId);

  /// Title of the confirmation before a room is deleted.
  ///
  /// In en, this message translates to:
  /// **'Delete room {roomId}?'**
  String deleteRoomTitle(String roomId);

  /// Confirms a deletion.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// A room whose deletion waits for other tabs to close it.
  ///
  /// In en, this message translates to:
  /// **'Deletion pending: close this room in your other tabs'**
  String get deleteRoomPending;

  /// Shown when a room could not be deleted.
  ///
  /// In en, this message translates to:
  /// **'Could not delete room {roomId}'**
  String deleteRoomFailed(String roomId);

  /// Confirms the creation of a room.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get create;

  /// Label of the password field of a room.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get password;

  /// Helper text of the password field.
  ///
  /// In en, this message translates to:
  /// **'At least {count} characters'**
  String passwordMinLength(int count);

  /// Below the password proposed for a new room.
  ///
  /// In en, this message translates to:
  /// **'Anyone who knows it can join the room. It is saved on this device without encryption.'**
  String get passwordNote;

  /// Title of the page asking the password of a room.
  ///
  /// In en, this message translates to:
  /// **'Enter the room password'**
  String get enterPasswordTitle;

  /// Above the password field, in the page asking the password of a room and in the dialog of `changePassword`.
  ///
  /// In en, this message translates to:
  /// **'Enter the password you were given. If nobody is in the room now, the password you enter becomes the room password.'**
  String get enterPasswordNote;

  /// Label of the field joining a room, in an app with invite links.
  ///
  /// In en, this message translates to:
  /// **'Room ID or invite link'**
  String get roomIdOrInvite;

  /// Error of the field joining a room, for an address that is no invite link.
  ///
  /// In en, this message translates to:
  /// **'This is not a valid invite link'**
  String get inviteInvalid;

  /// Tooltip of the button copying the invite link of the room.
  ///
  /// In en, this message translates to:
  /// **'Copy invite link'**
  String get copyInvite;

  /// Shown after the invite link is copied.
  ///
  /// In en, this message translates to:
  /// **'Invite link copied. It contains the password.'**
  String get inviteCopied;

  /// Title of the question asked when an invite link has another password than the saved one.
  ///
  /// In en, this message translates to:
  /// **'Which password do you want to use?'**
  String get otherPasswordTitle;

  /// Text of that question.
  ///
  /// In en, this message translates to:
  /// **'The invite link has a different password from the one saved on this device. If you use it and it works, it replaces the saved one.'**
  String get otherPasswordNote;

  /// Answer: ignore the password of the invite link.
  ///
  /// In en, this message translates to:
  /// **'Keep the saved password'**
  String get keepSavedPassword;

  /// Answer: enter with the password of the invite link.
  ///
  /// In en, this message translates to:
  /// **'Use the one in the link'**
  String get useInvitePassword;

  /// Shown in a room whose server refused the password.
  ///
  /// In en, this message translates to:
  /// **'This is not the password the room is using now. You or someone else may have mistyped it, or a stranger may have joined first with a different one. You can keep writing: your changes stay on this device. After too many attempts, you have to wait a minute.'**
  String get roomPasswordRefused;

  /// Shown in a room with no place left, while the app keeps trying.
  ///
  /// In en, this message translates to:
  /// **'The room is full. The app keeps trying to join, and your changes stay on this device.'**
  String get roomFull;

  /// Shown in a room opened again in another tab, now read-only here.
  ///
  /// In en, this message translates to:
  /// **'This room is now open in another tab of this browser. This tab is read-only.'**
  String get roomReplaced;

  /// Enters the room again with the same password.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get tryAgain;

  /// Button entering the room with another password, and title of the dialog it opens. It does not change the password for the people already in the room.
  ///
  /// In en, this message translates to:
  /// **'Use another password'**
  String get changePassword;

  /// Takes the room back from the other tab.
  ///
  /// In en, this message translates to:
  /// **'Use here'**
  String get useHere;

  /// Button of the home screen, opening the page on what the app is.
  ///
  /// In en, this message translates to:
  /// **'What is {appName}?'**
  String aboutApp(String appName);

  /// Settings section, with one switch, about sending error reports to the developer.
  ///
  /// In en, this message translates to:
  /// **'Error reports'**
  String get errorReports;

  /// The switch of the error reports section. It is off until the user turns it on.
  ///
  /// In en, this message translates to:
  /// **'Tell the developer when something goes wrong, without documents, passwords, names or room IDs'**
  String get errorReportsSubtitle;

  /// Title of the home screen card asking, once, whether to send error reports.
  ///
  /// In en, this message translates to:
  /// **'Help fix problems?'**
  String get errorReportsQuestion;

  /// What the card offers. It must promise no more and no less than what a report holds. The link to the privacy policy follows it.
  ///
  /// In en, this message translates to:
  /// **'When something goes wrong, the app can send the developer a report with the error, the app version and the system or browser you use. It never contains your documents, passwords, names or room IDs.'**
  String get errorReportsExplanation;

  /// Button of the card: turns the error reports on.
  ///
  /// In en, this message translates to:
  /// **'Send reports'**
  String get errorReportsAccept;

  /// Button of the card: leaves the error reports off. The card does not come back.
  ///
  /// In en, this message translates to:
  /// **'No, thanks'**
  String get errorReportsRefuse;
}

class _AppL10nDelegate extends LocalizationsDelegate<AppL10n> {
  const _AppL10nDelegate();

  @override
  Future<AppL10n> load(Locale locale) {
    return SynchronousFuture<AppL10n>(lookupAppL10n(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'de',
    'en',
    'es',
    'fr',
    'it',
    'pt',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppL10nDelegate old) => false;
}

AppL10n lookupAppL10n(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'de':
      return AppL10nDe();
    case 'en':
      return AppL10nEn();
    case 'es':
      return AppL10nEs();
    case 'fr':
      return AppL10nFr();
    case 'it':
      return AppL10nIt();
    case 'pt':
      return AppL10nPt();
  }

  throw FlutterError(
    'AppL10n.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
