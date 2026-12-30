// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_l10n.dart';

// ignore_for_file: type=lint

/// The translations for Portuguese (`pt`).
class AppL10nPt extends AppL10n {
  AppL10nPt([String locale = 'pt']) : super(locale);

  @override
  String get settings => 'Configurações';

  @override
  String get appearance => 'Aparência';

  @override
  String get language => 'Idioma';

  @override
  String get editorSection => 'Editor';

  @override
  String get links => 'Links';

  @override
  String get themeLight => 'Claro';

  @override
  String get themeDark => 'Escuro';

  @override
  String get themeSystem => 'Sistema';

  @override
  String get languageSystem => 'Sistema';

  @override
  String get lineNumbers => 'Números de linha';

  @override
  String get lineNumbersSubtitle => 'Mostra o número ao lado de cada linha';

  @override
  String get wordWrap => 'Quebra automática de linha';

  @override
  String get wordWrapSubtitle =>
      'Ajusta as linhas longas à largura do editor, sem rolagem horizontal';

  @override
  String get othersCursors => 'Cursores dos outros';

  @override
  String get othersCursorsSubtitle =>
      'Mostra em que ponto do documento os outros estão';

  @override
  String get markdownPreview => 'Documento de exemplo';

  @override
  String get markdownPreviewSubtitle =>
      'Mostra um documento de exemplo enquanto a sala está vazia';

  @override
  String get viewChangelog => 'Novidades';

  @override
  String get viewLicenses => 'Ver licenças';

  @override
  String get versionUnknown => '—';

  @override
  String get creditPrefix => 'Feito com crdt_lf · criado por ';

  @override
  String get linkRepo => 'GitHub';

  @override
  String get linkAppSource => 'Código-fonte do app';

  @override
  String get linkDocs => 'Documentação do crdt_lf';

  @override
  String get linkPrivacy => 'Política de privacidade';

  @override
  String get yourName => 'Seu nome';

  @override
  String get createRoom => 'Criar nova sala';

  @override
  String get join => 'Entrar';

  @override
  String get roomId => 'ID da sala';

  @override
  String get recentlyOpened => 'Abertas recentemente';

  @override
  String colorOption(int index, int count) {
    return 'Cor $index de $count';
  }

  @override
  String get chooseColor => 'Escolher uma cor personalizada';

  @override
  String get colorDialogTitle => 'Sua cor';

  @override
  String get relativeJustNow => 'agora mesmo';

  @override
  String relativeMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count min',
      one: 'há 1 min',
    );
    return '$_temp0';
  }

  @override
  String relativeHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count h',
      one: 'há 1 h',
    );
    return '$_temp0';
  }

  @override
  String get relativeYesterday => 'ontem';

  @override
  String relativeDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'há $count dias',
    );
    return '$_temp0';
  }

  @override
  String roomTitle(String roomId) {
    return 'Sala $roomId';
  }

  @override
  String get copyRoomId => 'Copiar ID da sala';

  @override
  String get roomIdCopied => 'ID da sala copiado';

  @override
  String get viewModeEdit => 'Editar';

  @override
  String get viewModeSplit => 'Dividido';

  @override
  String get viewModeView => 'Prévia';

  @override
  String get changelog => 'Novidades';

  @override
  String get changelogLoadError => 'Não foi possível carregar as novidades.';

  @override
  String get statusConnected => 'Conectado';

  @override
  String get statusConnecting => 'Conectando…';

  @override
  String get statusReconnecting => 'Reconectando…';

  @override
  String get statusDisconnected => 'Desconectado';

  @override
  String get statusError => 'Erro de conexão';

  @override
  String get statusUnsupported => 'Atualização necessária';

  @override
  String get anonymousUser => 'Anônimo';

  @override
  String get exportDocument => 'Exportar documento';

  @override
  String exportAs(String format) {
    return 'Exportar como $format';
  }

  @override
  String get exportFileName => 'Nome do arquivo';

  @override
  String exportSaved(String fileName) {
    return '$fileName salvo';
  }

  @override
  String exportFailed(String error) {
    return 'Falha ao exportar: $error';
  }

  @override
  String get cancel => 'Cancelar';

  @override
  String get save => 'Salvar';

  @override
  String get shortcutUndo => 'Desfazer';

  @override
  String get shortcutRedo => 'Refazer';

  @override
  String get shortcutBold => 'Negrito';

  @override
  String get shortcutItalic => 'Itálico';

  @override
  String get shortcutStrikethrough => 'Tachado';

  @override
  String get shortcutInlineCode => 'Código inline';

  @override
  String get shortcutHeading1 => 'Título 1';

  @override
  String get shortcutHeading2 => 'Título 2';

  @override
  String get shortcutHeading3 => 'Título 3';

  @override
  String get shortcutQuote => 'Citação';

  @override
  String get shortcutBulletList => 'Lista com marcadores';

  @override
  String get shortcutLink => 'Link';

  @override
  String get shortcutImage => 'Imagem';

  @override
  String get historyTitle => 'Histórico de versões';

  @override
  String historyChange(int current, int total) {
    return 'Alteração $current de $total';
  }

  @override
  String get historyInitial => 'Estado inicial';

  @override
  String get historyYou => 'Você';

  @override
  String get historyPrevious => 'Alteração anterior';

  @override
  String get historyNext => 'Próxima alteração';

  @override
  String get historyEmpty => 'Nenhuma alteração ainda';

  @override
  String get seeAllRooms => 'Ver todas';

  @override
  String get roomsTitle => 'Suas salas';

  @override
  String get noRooms => 'Nenhuma sala neste dispositivo';

  @override
  String deleteRoom(String roomId) {
    return 'Excluir a sala $roomId';
  }

  @override
  String deleteRoomTitle(String roomId) {
    return 'Excluir a sala $roomId?';
  }

  @override
  String get delete => 'Excluir';

  @override
  String get deleteRoomPending =>
      'Exclusão pendente: feche a sala nas outras abas';

  @override
  String deleteRoomFailed(String roomId) {
    return 'Não foi possível excluir a sala $roomId';
  }

  @override
  String get create => 'Criar';

  @override
  String get password => 'Senha';

  @override
  String passwordMinLength(int count) {
    return 'Pelo menos $count caracteres';
  }

  @override
  String get passwordNote =>
      'Quem souber a senha pode entrar na sala. A senha fica salva neste dispositivo sem criptografia.';

  @override
  String get enterPasswordTitle => 'Senha da sala';

  @override
  String get enterPasswordNote =>
      'Digite a senha que você recebeu. Se não houver ninguém na sala agora, a que você digitar será a senha da sala.';

  @override
  String get roomIdOrInvite => 'ID da sala ou link de convite';

  @override
  String get inviteInvalid => 'Link de convite inválido';

  @override
  String get copyInvite => 'Copiar link de convite';

  @override
  String get inviteCopied => 'Link de convite copiado. Ele contém a senha.';

  @override
  String get otherPasswordTitle => 'Qual senha você quer usar?';

  @override
  String get otherPasswordNote =>
      'O link de convite contém uma senha diferente da que está salva neste dispositivo. Se você usar a do link e ela funcionar, a senha salva será substituída.';

  @override
  String get keepSavedPassword => 'Usar a senha salva';

  @override
  String get useInvitePassword => 'Usar a senha do link';

  @override
  String get roomPasswordRefused =>
      'No momento, a sala está usando outra senha. Pode ter havido um erro de digitação, seu ou de outra pessoa. Também é possível que um desconhecido tenha entrado antes com uma senha diferente. Você pode continuar escrevendo: suas alterações ficam neste dispositivo. Depois de muitas tentativas, será preciso esperar um minuto.';

  @override
  String get roomFull =>
      'A sala está cheia. O app continua tentando entrar, e suas alterações ficam neste dispositivo.';

  @override
  String get roomReplaced =>
      'Esta sala agora está aberta em outra aba deste navegador. Aqui você só pode ler.';

  @override
  String get tryAgain => 'Tentar de novo';

  @override
  String get changePassword => 'Usar outra senha';

  @override
  String get useHere => 'Usar aqui';

  @override
  String aboutApp(String appName) {
    return 'O que é o $appName?';
  }

  @override
  String get errorReports => 'Relatórios de erros';

  @override
  String get errorReportsSubtitle =>
      'Avisa o desenvolvedor quando algo dá errado, sem documentos, senhas, nomes ou IDs de salas';

  @override
  String get errorReportsQuestion => 'Quer ajudar a resolver problemas?';

  @override
  String get errorReportsExplanation =>
      'Quando algo dá errado, o app pode enviar ao desenvolvedor um relatório com o erro, a versão do app e o sistema ou navegador que você usa. Ele nunca contém seus documentos, senhas, nomes ou IDs de salas.';

  @override
  String get errorReportsAccept => 'Enviar relatórios';

  @override
  String get errorReportsRefuse => 'Não enviar';
}
