// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for French (`fr`).
class AppL10nFr extends AppL10n {
  AppL10nFr([String locale = 'fr']) : super(locale);

  @override
  String get settings => 'Paramètres';

  @override
  String get appearance => 'Apparence';

  @override
  String get language => 'Langue';

  @override
  String get editorSection => 'Éditeur';

  @override
  String get links => 'Liens';

  @override
  String get themeLight => 'Clair';

  @override
  String get themeDark => 'Sombre';

  @override
  String get themeSystem => 'Système';

  @override
  String get languageSystem => 'Système';

  @override
  String get lineNumbers => 'Numéros de ligne';

  @override
  String get lineNumbersSubtitle =>
      'Affiche le numéro de chaque ligne dans la marge';

  @override
  String get wordWrap => 'Retour à la ligne automatique';

  @override
  String get wordWrapSubtitle =>
      'Adapte les longues lignes à la largeur de l’éditeur, sans défilement horizontal';

  @override
  String get othersCursors => 'Curseurs des autres';

  @override
  String get othersCursorsSubtitle =>
      'Affiche la position des autres dans le document';

  @override
  String get markdownPreview => 'Document d’exemple';

  @override
  String get markdownPreviewSubtitle =>
      'Affiche un exemple de document tant que le salon est vide';

  @override
  String get viewChangelog => 'Nouveautés';

  @override
  String get viewLicenses => 'Voir les licences';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Basé sur crdt_lf · créé par ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Code source de l’app';

  @override
  String get linkDocs => 'Documentation de crdt_lf';

  @override
  String get linkPrivacy => 'Politique de confidentialité';

  @override
  String get yourName => 'Votre nom';

  @override
  String get createRoom => 'Créer un nouveau salon';

  @override
  String get join => 'Rejoindre';

  @override
  String get roomId => 'ID du salon';

  @override
  String get recentlyOpened => 'Ouverts récemment';

  @override
  String colorOption(int index, int count) {
    return 'Couleur $index sur $count';
  }

  @override
  String get chooseColor => 'Choisir une couleur personnalisée';

  @override
  String get colorDialogTitle => 'Votre couleur';

  @override
  String get relativeJustNow => 'à l’instant';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count min',
      one: 'il y a 1 min',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count h',
      one: 'il y a 1 h',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'hier';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'il y a $count jours',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Salon $roomId';
  }

  @override
  String get copyRoomId => 'Copier l’ID du salon';

  @override
  String get roomIdCopied => 'ID du salon copié';

  @override
  String get viewModeEdit => 'Édition';

  @override
  String get viewModeSplit => 'Les deux';

  @override
  String get viewModeView => 'Aperçu';

  @override
  String get changelog => 'Nouveautés';

  @override
  String get changelogLoadError => 'Impossible de charger les nouveautés.';

  @override
  String get statusConnected => 'Connecté';

  @override
  String get statusConnecting => 'Connexion…';

  @override
  String get statusReconnecting => 'Reconnexion…';

  @override
  String get statusDisconnected => 'Déconnecté';

  @override
  String get statusError => 'Erreur de connexion';

  @override
  String get statusUnsupported => 'Mise à jour requise';

  @override
  String get anonymousUser => 'Anonyme';

  @override
  String get exportDocument => 'Exporter le document';

  @override
  String exportAs(String format) {
    return 'Exporter en $format';
  }

  @override
  String get exportFileName => 'Nom du fichier';

  @override
  String exportSaved(String fileName) {
    return '$fileName enregistré';
  }

  @override
  String exportFailed(String error) {
    return 'Échec de l’export : $error';
  }

  @override
  String get cancel => 'Annuler';

  @override
  String get save => 'Enregistrer';

  @override
  String get shortcutUndo => 'Annuler';

  @override
  String get shortcutRedo => 'Rétablir';

  @override
  String get shortcutBold => 'Gras';

  @override
  String get shortcutItalic => 'Italique';

  @override
  String get shortcutStrikethrough => 'Barré';

  @override
  String get shortcutInlineCode => 'Code';

  @override
  String get shortcutHeading1 => 'Titre 1';

  @override
  String get shortcutHeading2 => 'Titre 2';

  @override
  String get shortcutHeading3 => 'Titre 3';

  @override
  String get shortcutQuote => 'Citation';

  @override
  String get shortcutBulletList => 'Liste à puces';

  @override
  String get shortcutLink => 'Lien';

  @override
  String get shortcutImage => 'Image';

  @override
  String get historyTitle => 'Historique des versions';

  @override
  String historyChange(int current, int total) {
    return 'Modification $current sur $total';
  }

  @override
  String get historyInitial => 'État initial';

  @override
  String get historyYou => 'Vous';

  @override
  String get historyPrevious => 'Modification précédente';

  @override
  String get historyNext => 'Modification suivante';

  @override
  String get historyEmpty => 'Aucune modification';

  @override
  String get seeAllRooms => 'Voir tout';

  @override
  String get roomsTitle => 'Vos salons';

  @override
  String get noRooms => 'Aucun salon sur cet appareil';

  @override
  String deleteRoom(String roomId) {
    return 'Supprimer le salon $roomId';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return 'Supprimer le salon $roomId ?';
  }

  @override
  String get delete => 'Supprimer';

  @override
  String get deleteRoomPending =>
      'Suppression en attente : fermez le salon dans les autres onglets';

  @override
  String deleteRoomFailed(String roomId) {
    return 'Impossible de supprimer le salon $roomId';
  }

  @override
  String get create => 'Créer';

  @override
  String get password => 'Mot de passe';

  @override
  String passwordMinLength(int count) {
    return 'Au moins $count caractères';
  }

  @override
  String get passwordNote =>
      'Toute personne qui le connaît peut rejoindre le salon. Il est enregistré sans chiffrement sur cet appareil.';

  @override
  String get enterPasswordTitle => 'Mot de passe du salon';

  @override
  String get enterPasswordNote =>
      'Saisissez le mot de passe que vous avez reçu. S’il n’y a personne dans le salon en ce moment, ce mot de passe deviendra celui du salon.';

  @override
  String get roomIdOrInvite => 'ID du salon ou lien d’invitation';

  @override
  String get inviteInvalid => 'Ce lien d’invitation n’est pas valide';

  @override
  String get copyInvite => 'Copier le lien d’invitation';

  @override
  String get inviteCopied =>
      'Lien d’invitation copié. Il contient le mot de passe.';

  @override
  String get otherPasswordTitle => 'Quel mot de passe voulez-vous utiliser ?';

  @override
  String get otherPasswordNote =>
      'Le lien d’invitation contient un mot de passe différent de celui qui est enregistré sur cet appareil. Si vous utilisez celui du lien et qu’il fonctionne, il remplacera le mot de passe enregistré.';

  @override
  String get keepSavedPassword => 'Utiliser celui déjà enregistré';

  @override
  String get useInvitePassword => 'Utiliser celui du lien';

  @override
  String get roomPasswordRefused =>
      'Le salon utilise actuellement un autre mot de passe. Vous ou quelqu’un d’autre avez peut-être fait une faute de frappe. Il se peut aussi qu’un inconnu soit entré en premier, avec un mot de passe différent. Vous pouvez continuer à écrire : vos modifications restent sur cet appareil. Après trop de tentatives, vous devrez attendre une minute.';

  @override
  String get roomFull =>
      'Le salon est complet. L’app réessaie automatiquement ; en attendant, vos modifications restent sur cet appareil.';

  @override
  String get roomReplaced =>
      'Ce salon est maintenant ouvert dans un autre onglet de ce navigateur. Ici, il est en lecture seule.';

  @override
  String get tryAgain => 'Réessayer';

  @override
  String get changePassword => 'Utiliser un autre mot de passe';

  @override
  String get useHere => 'Reprendre ici';

  @override
  String aboutApp(String appName) {
    return 'Qu’est-ce que $appName ?';
  }

  @override
  String get errorReports => 'Rapports d’erreur';

  @override
  String get errorReportsSubtitle =>
      'Prévient le développeur en cas de problème, sans documents, mots de passe, noms ni ID de salons';

  @override
  String get errorReportsQuestion =>
      'Voulez-vous aider à résoudre les problèmes ?';

  @override
  String get errorReportsExplanation =>
      'En cas de problème, l’app peut envoyer au développeur un rapport avec l’erreur, la version de l’app et le système ou le navigateur que vous utilisez. Vos documents, mots de passe, noms et ID de salons n’y figurent jamais.';

  @override
  String get errorReportsAccept => 'Envoyer les rapports';

  @override
  String get errorReportsRefuse => 'Non, merci';
}
