// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for Italian (`it`).
class AppL10nIt extends AppL10n {
  AppL10nIt([String locale = 'it']) : super(locale);

  @override
  String get settings => 'Impostazioni';

  @override
  String get appearance => 'Aspetto';

  @override
  String get language => 'Lingua';

  @override
  String get editorSection => 'Editor';

  @override
  String get links => 'Collegamenti';

  @override
  String get themeLight => 'Chiaro';

  @override
  String get themeDark => 'Scuro';

  @override
  String get themeSystem => 'Sistema';

  @override
  String get languageSystem => 'Sistema';

  @override
  String get lineNumbers => 'Numeri di riga';

  @override
  String get lineNumbersSubtitle => 'Mostra il numero accanto a ogni riga';

  @override
  String get wordWrap => 'A capo automatico';

  @override
  String get wordWrapSubtitle =>
      'Manda a capo le righe lunghe, senza scorrimento orizzontale';

  @override
  String get othersCursors => 'Cursori degli altri';

  @override
  String get othersCursorsSubtitle =>
      'Mostra in che punto del documento si trovano gli altri';

  @override
  String get markdownPreview => 'Documento di esempio';

  @override
  String get markdownPreviewSubtitle =>
      'Mostra un documento di esempio quando la stanza è vuota';

  @override
  String get viewChangelog => 'Novità';

  @override
  String get viewLicenses => 'Vedi le licenze';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Basato su crdt_lf · creato da ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Codice sorgente dell’app';

  @override
  String get linkDocs => 'Documentazione di crdt_lf';

  @override
  String get linkPrivacy => 'Informativa sulla privacy';

  @override
  String get yourName => 'Il tuo nome';

  @override
  String get createRoom => 'Crea una nuova stanza';

  @override
  String get join => 'Entra';

  @override
  String get roomId => 'ID della stanza';

  @override
  String get recentlyOpened => 'Aperte di recente';

  @override
  String colorOption(int index, int count) {
    return 'Colore $index di $count';
  }

  @override
  String get chooseColor => 'Scegli un colore a piacere';

  @override
  String get colorDialogTitle => 'Il tuo colore';

  @override
  String get relativeJustNow => 'poco fa';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count min fa',
      one: '1 min fa',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count h fa',
      one: '1 h fa',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'ieri';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count giorni fa',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Stanza $roomId';
  }

  @override
  String get copyRoomId => 'Copia l’ID della stanza';

  @override
  String get roomIdCopied => 'ID della stanza copiato';

  @override
  String get viewModeEdit => 'Modifica';

  @override
  String get viewModeSplit => 'Affiancato';

  @override
  String get viewModeView => 'Anteprima';

  @override
  String get changelog => 'Novità';

  @override
  String get changelogLoadError => 'Impossibile caricare le novità.';

  @override
  String get statusConnected => 'Connesso';

  @override
  String get statusConnecting => 'Connessione…';

  @override
  String get statusReconnecting => 'Riconnessione…';

  @override
  String get statusDisconnected => 'Disconnesso';

  @override
  String get statusError => 'Errore di connessione';

  @override
  String get statusUnsupported => 'Aggiornamento necessario';

  @override
  String get anonymousUser => 'Anonimo';

  @override
  String get exportDocument => 'Esporta il documento';

  @override
  String exportAs(String format) {
    return 'Esporta come $format';
  }

  @override
  String get exportFileName => 'Nome del file';

  @override
  String exportSaved(String fileName) {
    return 'File salvato: $fileName';
  }

  @override
  String exportFailed(String error) {
    return 'Esportazione non riuscita: $error';
  }

  @override
  String get cancel => 'Annulla';

  @override
  String get save => 'Salva';

  @override
  String get shortcutUndo => 'Annulla';

  @override
  String get shortcutRedo => 'Ripristina';

  @override
  String get shortcutBold => 'Grassetto';

  @override
  String get shortcutItalic => 'Corsivo';

  @override
  String get shortcutStrikethrough => 'Barrato';

  @override
  String get shortcutInlineCode => 'Codice inline';

  @override
  String get shortcutHeading1 => 'Titolo 1';

  @override
  String get shortcutHeading2 => 'Titolo 2';

  @override
  String get shortcutHeading3 => 'Titolo 3';

  @override
  String get shortcutQuote => 'Citazione';

  @override
  String get shortcutBulletList => 'Elenco puntato';

  @override
  String get shortcutLink => 'Collegamento';

  @override
  String get shortcutImage => 'Immagine';

  @override
  String get historyTitle => 'Cronologia delle versioni';

  @override
  String historyChange(int current, int total) {
    return 'Modifica $current di $total';
  }

  @override
  String get historyInitial => 'Stato iniziale';

  @override
  String get historyYou => 'Tu';

  @override
  String get historyPrevious => 'Modifica precedente';

  @override
  String get historyNext => 'Modifica successiva';

  @override
  String get historyEmpty => 'Nessuna modifica';

  @override
  String get seeAllRooms => 'Vedi tutte';

  @override
  String get roomsTitle => 'Le tue stanze';

  @override
  String get noRooms => 'Nessuna stanza su questo dispositivo';

  @override
  String deleteRoom(String roomId) {
    return 'Elimina la stanza $roomId';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return 'Eliminare la stanza $roomId?';
  }

  @override
  String get delete => 'Elimina';

  @override
  String get deleteRoomPending =>
      'Eliminazione in attesa: chiudi la stanza nelle altre schede';

  @override
  String deleteRoomFailed(String roomId) {
    return 'Impossibile eliminare la stanza $roomId';
  }

  @override
  String get create => 'Crea';

  @override
  String get password => 'Password';

  @override
  String passwordMinLength(int count) {
    return 'Almeno $count caratteri';
  }

  @override
  String get passwordNote =>
      'Chi la conosce può entrare nella stanza. Viene salvata su questo dispositivo senza cifratura.';

  @override
  String get enterPasswordTitle => 'Password della stanza';

  @override
  String get enterPasswordNote =>
      'Inserisci la password che hai ricevuto. Se in questo momento nella stanza non c’è nessuno, la password della stanza sarà quella che inserisci tu.';

  @override
  String get roomIdOrInvite => 'ID stanza o link d’invito';

  @override
  String get inviteInvalid => 'Link d’invito non valido';

  @override
  String get copyInvite => 'Copia il link d’invito';

  @override
  String get inviteCopied => 'Link d’invito copiato. Contiene la password.';

  @override
  String get otherPasswordTitle => 'Quale password vuoi usare?';

  @override
  String get otherPasswordNote =>
      'Il link d’invito contiene una password diversa da quella salvata su questo dispositivo. Se usi quella del link e funziona, sostituirà quella salvata.';

  @override
  String get keepSavedPassword => 'Usa quella salvata';

  @override
  String get useInvitePassword => 'Usa quella del link';

  @override
  String get roomPasswordRefused =>
      'Al momento la stanza usa un’altra password. Forse c’è stato un errore di battitura, tuo o di qualcun altro, oppure un estraneo è entrato per primo con una password diversa. Puoi continuare a scrivere: le modifiche restano su questo dispositivo. Dopo troppi tentativi dovrai aspettare un minuto.';

  @override
  String get roomFull =>
      'La stanza è piena. L’app riprova automaticamente; nel frattempo le tue modifiche restano su questo dispositivo.';

  @override
  String get roomReplaced =>
      'Questa stanza ora è aperta in un’altra scheda di questo browser. Qui puoi solo leggere.';

  @override
  String get tryAgain => 'Riprova';

  @override
  String get changePassword => 'Usa un’altra password';

  @override
  String get useHere => 'Usa qui';

  @override
  String aboutApp(String appName) {
    return 'Che cos’è $appName?';
  }

  @override
  String get errorReports => 'Segnalazioni di errori';

  @override
  String get errorReportsSubtitle =>
      'Avvisa lo sviluppatore quando qualcosa non funziona, senza documenti, password, nomi o ID delle stanze';

  @override
  String get errorReportsQuestion => 'Vuoi aiutare a risolvere i problemi?';

  @override
  String get errorReportsExplanation =>
      'Quando qualcosa non funziona, l’app può inviare allo sviluppatore una segnalazione con l’errore, la versione dell’app e il sistema o il browser che usi. Non contiene mai i tuoi documenti, le password, i nomi o gli ID delle stanze.';

  @override
  String get errorReportsAccept => 'Invia segnalazioni';

  @override
  String get errorReportsRefuse => 'No, grazie';
}
