// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for German (`de`).
class AppL10nDe extends AppL10n {
  AppL10nDe([String locale = 'de']) : super(locale);

  @override
  String get settings => 'Einstellungen';

  @override
  String get appearance => 'Darstellung';

  @override
  String get language => 'Sprache';

  @override
  String get editorSection => 'Editor';

  @override
  String get links => 'Links';

  @override
  String get themeLight => 'Hell';

  @override
  String get themeDark => 'Dunkel';

  @override
  String get themeSystem => 'System';

  @override
  String get languageSystem => 'System';

  @override
  String get lineNumbers => 'Zeilennummern';

  @override
  String get lineNumbersSubtitle => 'Zeigt vor jeder Zeile die Nummer an';

  @override
  String get wordWrap => 'Zeilenumbruch';

  @override
  String get wordWrapSubtitle =>
      'Bricht lange Zeilen um, statt horizontal zu scrollen';

  @override
  String get othersCursors => 'Cursor der anderen';

  @override
  String get othersCursorsSubtitle =>
      'Zeigt an, wo sich die anderen im Dokument befinden';

  @override
  String get markdownPreview => 'Beispieldokument';

  @override
  String get markdownPreviewSubtitle =>
      'Zeigt ein Beispieldokument an, solange der Raum leer ist';

  @override
  String get viewChangelog => 'Neuerungen';

  @override
  String get viewLicenses => 'Lizenzen ansehen';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Basiert auf crdt_lf · erstellt von ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Quellcode der App';

  @override
  String get linkDocs => 'crdt_lf-Dokumentation';

  @override
  String get linkPrivacy => 'Datenschutzerklärung';

  @override
  String get yourName => 'Dein Name';

  @override
  String get createRoom => 'Neuen Raum erstellen';

  @override
  String get join => 'Beitreten';

  @override
  String get roomId => 'Raum-ID';

  @override
  String get recentlyOpened => 'Zuletzt geöffnet';

  @override
  String colorOption(int index, int count) {
    return 'Farbe $index von $count';
  }

  @override
  String get chooseColor => 'Eigene Farbe wählen';

  @override
  String get colorDialogTitle => 'Deine Farbe';

  @override
  String get relativeJustNow => 'gerade eben';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'vor $count Min.',
      one: 'vor 1 Min.',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'vor $count Std.',
      one: 'vor 1 Std.',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'gestern';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'vor $count Tagen',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Raum $roomId';
  }

  @override
  String get copyRoomId => 'Raum-ID kopieren';

  @override
  String get roomIdCopied => 'Raum-ID kopiert';

  @override
  String get viewModeEdit => 'Bearbeiten';

  @override
  String get viewModeSplit => 'Geteilt';

  @override
  String get viewModeView => 'Vorschau';

  @override
  String get changelog => 'Neuerungen';

  @override
  String get changelogLoadError =>
      'Die Neuerungen konnten nicht geladen werden.';

  @override
  String get statusConnected => 'Verbunden';

  @override
  String get statusConnecting => 'Verbinde…';

  @override
  String get statusReconnecting => 'Verbinde erneut…';

  @override
  String get statusDisconnected => 'Getrennt';

  @override
  String get statusError => 'Verbindungsfehler';

  @override
  String get statusUnsupported => 'Update erforderlich';

  @override
  String get anonymousUser => 'Anonym';

  @override
  String get exportDocument => 'Dokument exportieren';

  @override
  String exportAs(String format) {
    return 'Als $format exportieren';
  }

  @override
  String get exportFileName => 'Dateiname';

  @override
  String exportSaved(String fileName) {
    return '$fileName gespeichert';
  }

  @override
  String exportFailed(String error) {
    return 'Export fehlgeschlagen: $error';
  }

  @override
  String get cancel => 'Abbrechen';

  @override
  String get save => 'Speichern';

  @override
  String get shortcutUndo => 'Rückgängig';

  @override
  String get shortcutRedo => 'Wiederholen';

  @override
  String get shortcutBold => 'Fett';

  @override
  String get shortcutItalic => 'Kursiv';

  @override
  String get shortcutStrikethrough => 'Durchgestrichen';

  @override
  String get shortcutInlineCode => 'Inline-Code';

  @override
  String get shortcutHeading1 => 'Überschrift 1';

  @override
  String get shortcutHeading2 => 'Überschrift 2';

  @override
  String get shortcutHeading3 => 'Überschrift 3';

  @override
  String get shortcutQuote => 'Zitat';

  @override
  String get shortcutBulletList => 'Aufzählung';

  @override
  String get shortcutLink => 'Link';

  @override
  String get shortcutImage => 'Bild';

  @override
  String get historyTitle => 'Versionsverlauf';

  @override
  String historyChange(int current, int total) {
    return 'Änderung $current von $total';
  }

  @override
  String get historyInitial => 'Ausgangszustand';

  @override
  String get historyYou => 'Du';

  @override
  String get historyPrevious => 'Vorherige Änderung';

  @override
  String get historyNext => 'Nächste Änderung';

  @override
  String get historyEmpty => 'Noch keine Änderungen';

  @override
  String get seeAllRooms => 'Alle anzeigen';

  @override
  String get roomsTitle => 'Deine Räume';

  @override
  String get noRooms => 'Keine Räume auf diesem Gerät';

  @override
  String deleteRoom(String roomId) {
    return 'Raum $roomId löschen';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return 'Raum $roomId löschen?';
  }

  @override
  String get delete => 'Löschen';

  @override
  String get deleteRoomPending =>
      'Wird gelöscht, sobald du den Raum in den anderen Tabs schließt';

  @override
  String deleteRoomFailed(String roomId) {
    return 'Raum $roomId konnte nicht gelöscht werden';
  }

  @override
  String get create => 'Erstellen';

  @override
  String get password => 'Passwort';

  @override
  String passwordMinLength(int count) {
    return 'Mindestens $count Zeichen';
  }

  @override
  String get passwordNote =>
      'Wer das Passwort kennt, kann dem Raum beitreten. Es wird auf diesem Gerät unverschlüsselt gespeichert.';

  @override
  String get enterPasswordTitle => 'Raumpasswort eingeben';

  @override
  String get enterPasswordNote =>
      'Gib das Passwort ein, das du bekommen hast. Wenn gerade niemand im Raum ist, wird deine Eingabe zum Raumpasswort.';

  @override
  String get roomIdOrInvite => 'Raum-ID oder Einladungslink';

  @override
  String get inviteInvalid => 'Das ist kein gültiger Einladungslink';

  @override
  String get copyInvite => 'Einladungslink kopieren';

  @override
  String get inviteCopied => 'Einladungslink kopiert. Er enthält das Passwort.';

  @override
  String get otherPasswordTitle => 'Welches Passwort möchtest du verwenden?';

  @override
  String get otherPasswordNote =>
      'Der Einladungslink enthält ein anderes Passwort als das auf diesem Gerät gespeicherte. Wenn du mit dem Passwort aus dem Link in den Raum kommst, ersetzt es das gespeicherte.';

  @override
  String get keepSavedPassword => 'Gespeichertes Passwort verwenden';

  @override
  String get useInvitePassword => 'Passwort aus dem Link verwenden';

  @override
  String get roomPasswordRefused =>
      'Im Raum gilt gerade ein anderes Passwort. Vielleicht hat sich jemand vertippt – du oder eine andere Person. Oder jemand Fremdes war zuerst im Raum, mit einem anderen Passwort. Du kannst weiterschreiben: Deine Änderungen bleiben auf diesem Gerät. Nach zu vielen Versuchen musst du eine Minute warten.';

  @override
  String get roomFull =>
      'Der Raum ist voll. Die App versucht es automatisch weiter. Bis dahin bleiben deine Änderungen auf diesem Gerät.';

  @override
  String get roomReplaced =>
      'Dieser Raum ist jetzt in einem anderen Tab dieses Browsers offen. Hier kannst du nur lesen.';

  @override
  String get tryAgain => 'Erneut versuchen';

  @override
  String get changePassword => 'Anderes Passwort verwenden';

  @override
  String get useHere => 'Hier weiterschreiben';

  @override
  String aboutApp(String appName) {
    return 'Was ist $appName?';
  }

  @override
  String get errorReports => 'Fehlerberichte';

  @override
  String get errorReportsSubtitle =>
      'Informiert den Entwickler, wenn etwas schiefgeht, ohne Dokumente, Passwörter, Namen oder Raum-IDs';

  @override
  String get errorReportsQuestion => 'Möchtest du helfen, Probleme zu beheben?';

  @override
  String get errorReportsExplanation =>
      'Wenn etwas schiefgeht, kann die App dem Entwickler einen Bericht mit dem Fehler, der App-Version und deinem System oder Browser senden. Deine Dokumente, Passwörter, Namen und Raum-IDs sind nie enthalten.';

  @override
  String get errorReportsAccept => 'Berichte senden';

  @override
  String get errorReportsRefuse => 'Nein, danke';
}
