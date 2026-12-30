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
  String get lineNumbersSubtitle => 'Muestra el número junto a cada línea';

  @override
  String get wordWrap => 'Ajuste de línea';

  @override
  String get wordWrapSubtitle =>
      'Ajusta las líneas largas al ancho del editor, sin desplazamiento horizontal';

  @override
  String get othersCursors => 'Cursores de los demás';

  @override
  String get othersCursorsSubtitle =>
      'Muestra en qué punto del documento están los demás';

  @override
  String get markdownPreview => 'Documento de ejemplo';

  @override
  String get markdownPreviewSubtitle =>
      'Muestra un documento de ejemplo mientras la sala está vacía';

  @override
  String get viewChangelog => 'Novedades';

  @override
  String get viewLicenses => 'Ver licencias';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Basado en crdt_lf · creado por ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Código fuente de la app';

  @override
  String get linkDocs => 'Documentación de crdt_lf';

  @override
  String get linkPrivacy => 'Política de privacidad';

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
  String get chooseColor => 'Elegir un color personalizado';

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
  String get viewModeSplit => 'Dividida';

  @override
  String get viewModeView => 'Vista previa';

  @override
  String get changelog => 'Novedades';

  @override
  String get changelogLoadError => 'No se pudieron cargar las novedades.';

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
      'Quien la conozca podrá entrar en la sala. Se guarda sin cifrar en este dispositivo.';

  @override
  String get enterPasswordTitle => 'Contraseña de la sala';

  @override
  String get enterPasswordNote =>
      'Escribe la contraseña que has recibido. Si ahora mismo no hay nadie en la sala, la que escribas será la contraseña de la sala.';

  @override
  String get roomIdOrInvite => 'Enlace de invitación o ID de la sala';

  @override
  String get inviteInvalid => 'El enlace de invitación no es válido';

  @override
  String get copyInvite => 'Copiar enlace de invitación';

  @override
  String get inviteCopied =>
      'Enlace de invitación copiado. Contiene la contraseña.';

  @override
  String get otherPasswordTitle => '¿Qué contraseña quieres usar?';

  @override
  String get otherPasswordNote =>
      'El enlace de invitación contiene una contraseña distinta de la guardada en este dispositivo. Si usas la del enlace y funciona, sustituirá a la guardada.';

  @override
  String get keepSavedPassword => 'Usar la guardada';

  @override
  String get useInvitePassword => 'Usar la del enlace';

  @override
  String get roomPasswordRefused =>
      'Ahora mismo la sala usa otra contraseña. Puede que alguien la haya escrito mal, tú u otra persona, o que un desconocido haya entrado antes con una distinta. Puedes seguir escribiendo: tus cambios se quedan en este dispositivo. Tras demasiados intentos, tendrás que esperar un minuto.';

  @override
  String get roomFull =>
      'La sala está llena. La app sigue intentando entrar, y tus cambios se quedan en este dispositivo.';

  @override
  String get roomReplaced =>
      'Esta sala está abierta ahora en otra pestaña de este navegador. Aquí solo puedes leer.';

  @override
  String get tryAgain => 'Reintentar';

  @override
  String get changePassword => 'Usar otra contraseña';

  @override
  String get useHere => 'Escribir aquí';

  @override
  String aboutApp(String appName) {
    return '¿Qué es $appName?';
  }

  @override
  String get errorReports => 'Informes de errores';

  @override
  String get errorReportsSubtitle =>
      'Avisa al desarrollador cuando algo falla, sin documentos, contraseñas, nombres ni ID de salas';

  @override
  String get errorReportsQuestion => '¿Quieres ayudar a solucionar problemas?';

  @override
  String get errorReportsExplanation =>
      'Cuando algo falla, la app puede enviar al desarrollador un informe con el error, la versión de la app y el sistema o el navegador que usas. Nunca contiene tus documentos, contraseñas, nombres ni ID de salas.';

  @override
  String get errorReportsAccept => 'Enviar informes';

  @override
  String get errorReportsRefuse => 'No, gracias';
}
