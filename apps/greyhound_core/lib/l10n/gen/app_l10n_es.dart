// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for Spanish Castilian (`es`).
class AppL10nEs extends AppL10n {
  AppL10nEs([String locale = 'es']) : super(locale);

  @override
  String get settings => 'Ajustes';

  @override
  String get appearance => 'Apariencia';

  @override
  String get language => 'Idioma';

  @override
  String get editorSection => 'Editor';

  @override
  String get links => 'Enlaces';

  @override
  String get themeLight => 'Claro';

  @override
  String get themeDark => 'Oscuro';

  @override
  String get themeSystem => 'Sistema';

  @override
  String get languageSystem => 'Sistema';

  @override
  String get lineNumbers => 'Números de línea';

  @override
  String get lineNumbersSubtitle =>
      'Muestra los números de línea junto al código fuente';

  @override
  String get wordWrap => 'Ajuste de línea';

  @override
  String get wordWrapSubtitle =>
      'Ajusta las líneas largas en vez de desplazar la vista en horizontal';

  @override
  String get markdownPreview => 'Vista previa de markdown';

  @override
  String get markdownPreviewSubtitle =>
      'Muestra un documento markdown de ejemplo mientras la sala está vacía';

  @override
  String get viewChangelog => 'Ver changelog';

  @override
  String get viewLicenses => 'Ver licencias';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Powered by crdt_lf · creado por ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Código de la app';

  @override
  String get linkDocs => 'Documentación de crdt_lf';

  @override
  String get yourName => 'Tu nombre';

  @override
  String get createRoom => 'Crear una sala nueva';

  @override
  String get join => 'Entrar';

  @override
  String get roomId => 'ID de la sala';

  @override
  String get recentlyOpened => 'Abiertas recientemente';

  @override
  String colorOption(int index, int count) {
    return 'Color $index de $count';
  }

  @override
  String get chooseColor => 'Elige tu propio color';

  @override
  String get colorDialogTitle => 'Tu color';

  @override
  String get relativeJustNow => 'ahora mismo';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'hace $count min',
      one: 'hace 1 min',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'hace $count h',
      one: 'hace 1 h',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'ayer';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'hace $count días',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Sala $roomId';
  }

  @override
  String get copyRoomId => 'Copiar ID de la sala';

  @override
  String get roomIdCopied => 'ID de la sala copiado';

  @override
  String get viewModeEdit => 'Editar';

  @override
  String get viewModeSplit => 'Dividido';

  @override
  String get viewModeView => 'Vista';

  @override
  String get changelog => 'Changelog';

  @override
  String get changelogLoadError => 'No se pudo cargar el changelog.';

  @override
  String get statusConnected => 'Conectado';

  @override
  String get statusConnecting => 'Conectando…';

  @override
  String get statusReconnecting => 'Reconectando…';

  @override
  String get statusDisconnected => 'Desconectado';

  @override
  String get statusError => 'Error de conexión';

  @override
  String get statusUnsupported => 'Actualización necesaria';

  @override
  String get anonymousUser => 'Anónimo';

  @override
  String get exportDocument => 'Exportar documento';

  @override
  String exportAs(String format) {
    return 'Exportar como $format';
  }

  @override
  String get exportFileName => 'Nombre del archivo';

  @override
  String exportSaved(String fileName) {
    return '$fileName guardado';
  }

  @override
  String exportFailed(String error) {
    return 'Error al exportar: $error';
  }

  @override
  String get cancel => 'Cancelar';

  @override
  String get save => 'Guardar';

  @override
  String get shortcutUndo => 'Deshacer';

  @override
  String get shortcutRedo => 'Rehacer';

  @override
  String get shortcutBold => 'Negrita';

  @override
  String get shortcutItalic => 'Cursiva';

  @override
  String get shortcutStrikethrough => 'Tachado';

  @override
  String get shortcutInlineCode => 'Código en línea';

  @override
  String get shortcutHeading1 => 'Título 1';

  @override
  String get shortcutHeading2 => 'Título 2';

  @override
  String get shortcutHeading3 => 'Título 3';

  @override
  String get shortcutQuote => 'Cita';

  @override
  String get shortcutBulletList => 'Lista con viñetas';

  @override
  String get shortcutLink => 'Enlace';

  @override
  String get shortcutImage => 'Imagen';

  @override
  String get historyTitle => 'Historial de versiones';

  @override
  String historyChange(int current, int total) {
    return 'Cambio $current de $total';
  }

  @override
  String get historyInitial => 'Estado inicial';

  @override
  String get historyYou => 'Tú';

  @override
  String get historyPrevious => 'Cambio anterior';

  @override
  String get historyNext => 'Cambio siguiente';

  @override
  String get historyEmpty => 'Aún no hay cambios';

  @override
  String get seeAllRooms => 'Ver todas';

  @override
  String get roomsTitle => 'Tus salas';

  @override
  String get noRooms => 'No hay salas en este dispositivo';

  @override
  String deleteRoom(String roomId) {
    return 'Eliminar la sala $roomId';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return '¿Eliminar la sala $roomId?';
  }

  @override
  String get delete => 'Eliminar';

  @override
  String get deleteRoomPending =>
      'Eliminación pendiente: cierra la sala en las otras pestañas';

  @override
  String deleteRoomFailed(String roomId) {
    return 'No se pudo eliminar la sala $roomId';
  }

  @override
  String get create => 'Crear';

  @override
  String get password => 'Contraseña';

  @override
  String passwordMinLength(int count) {
    return 'Al menos $count caracteres';
  }

  @override
  String get passwordNote =>
      'Quien la conoce puede entrar en la sala. Este dispositivo la guarda sin cifrar.';

  @override
  String get enterPasswordTitle => 'Contraseña de la sala';

  @override
  String get enterPasswordNote =>
      'Escribe la contraseña que has recibido. Si ahora no hay nadie en la sala, la que escribas pasa a ser la contraseña en uso.';

  @override
  String get roomIdOrInvite => 'ID de la sala o invitación';

  @override
  String get inviteInvalid => 'Esta dirección no es una invitación a una sala';

  @override
  String get copyInvite => 'Copiar la invitación';

  @override
  String get inviteCopied => 'Invitación copiada. Contiene la contraseña.';

  @override
  String get otherPasswordTitle => 'Otra contraseña para esta sala';

  @override
  String get otherPasswordNote =>
      'La invitación tiene una contraseña distinta de la guardada en este dispositivo. Si la nueva abre la sala, sustituye a la guardada.';

  @override
  String get keepSavedPassword => 'Mantener la guardada';

  @override
  String get useInvitePassword => 'Usar la de la invitación';

  @override
  String get roomPasswordRefused =>
      'No es la contraseña en uso ahora en la sala. Puede que alguien la haya escrito mal, o que un extraño haya entrado primero. Puedes seguir escribiendo: los cambios se quedan en este dispositivo. Después de muchos intentos, espera un minuto.';

  @override
  String get roomFull =>
      'La sala está llena. La app sigue intentando entrar, y tus cambios se quedan en este dispositivo.';

  @override
  String get roomReplaced =>
      'Esta sala está abierta ahora en otra pestaña de este navegador. Aquí solo puedes leer.';

  @override
  String get tryAgain => 'Reintentar';

  @override
  String get changePassword => 'Cambiar contraseña';

  @override
  String get useHere => 'Usar aquí';
}
