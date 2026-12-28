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
      'Affiche les numéros de ligne à côté du code source';

  @override
  String get wordWrap => 'Retour à la ligne';

  @override
  String get wordWrapSubtitle =>
      'Coupe les longues lignes au lieu de défiler horizontalement';

  @override
  String get markdownPreview => 'Aperçu markdown';

  @override
  String get markdownPreviewSubtitle =>
      'Affiche un document markdown d\'exemple tant que la salle est vide';

  @override
  String get viewChangelog => 'Voir le changelog';

  @override
  String get viewLicenses => 'Voir les licences';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Powered by crdt_lf · créé par ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Code source de l\'app';

  @override
  String get linkDocs => 'Documentation crdt_lf';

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
  String get chooseColor => 'Choisir votre propre couleur';

  @override
  String get colorDialogTitle => 'Votre couleur';

  @override
  String get relativeJustNow => 'à l\'instant';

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
  String get copyRoomId => 'Copier l\'ID du salon';

  @override
  String get roomIdCopied => 'ID du salon copié';

  @override
  String get viewModeEdit => 'Modifier';

  @override
  String get viewModeSplit => 'Partagé';

  @override
  String get viewModeView => 'Aperçu';

  @override
  String get changelog => 'Changelog';

  @override
  String get changelogLoadError => 'Impossible de charger le changelog.';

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
    return 'Échec de l\'export : $error';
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
  String get shortcutInlineCode => 'Code inline';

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
    return 'Supprimer le salon $roomId ?';
  }

  @override
  String get delete => 'Supprimer';

  @override
  String get deleteRoomPending =>
      'Suppression en attente : fermez le salon dans les autres onglets';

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
      'Toute personne qui le connaît peut entrer dans le salon. Cet appareil l\'enregistre sans le chiffrer.';

  @override
  String get enterPasswordTitle => 'Mot de passe du salon';

  @override
  String get enterPasswordNote =>
      'Écrivez le mot de passe que vous avez reçu. Si personne n\'est dans le salon en ce moment, le vôtre devient le mot de passe en cours.';

  @override
  String get roomIdOrInvite => 'ID du salon ou invitation';

  @override
  String get inviteInvalid =>
      'Cette adresse n\'est pas une invitation à un salon';

  @override
  String get copyInvite => 'Copier l\'invitation';

  @override
  String get inviteCopied =>
      'Invitation copiée. Elle contient le mot de passe.';

  @override
  String get otherPasswordTitle => 'Un autre mot de passe pour ce salon';

  @override
  String get otherPasswordNote =>
      'L\'invitation a un mot de passe différent de celui enregistré sur cet appareil. Si le nouveau ouvre le salon, il remplace celui enregistré.';

  @override
  String get keepSavedPassword => 'Garder celui enregistré';

  @override
  String get useInvitePassword => 'Utiliser celui de l\'invitation';

  @override
  String get roomPasswordRefused =>
      'Ce n\'est pas le mot de passe utilisé en ce moment dans le salon. Quelqu\'un l\'a peut-être mal écrit, ou un inconnu est peut-être entré en premier. Vous pouvez continuer à écrire : les modifications restent sur cet appareil. Après de nombreux essais, attendez une minute.';

  @override
  String get roomFull =>
      'Le salon est plein. L\'app continue d\'essayer d\'entrer, et vos modifications restent sur cet appareil.';

  @override
  String get roomReplaced =>
      'Ce salon est maintenant ouvert dans un autre onglet de ce navigateur. Ici, vous pouvez seulement lire.';

  @override
  String get tryAgain => 'Réessayer';

  @override
  String get changePassword => 'Changer le mot de passe';

  @override
  String get useHere => 'Utiliser ici';
}
