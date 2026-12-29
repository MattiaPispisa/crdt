// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_socket_sync/web_socket_relay_client.dart';
import 'package:flutter/material.dart';
import 'package:greyhound_core/greyhound_core.dart';
import 'package:greyhound_markdown_client/about/about.dart';

/// The Greyhound Markdown app: a Hive storage and a relay client.
const GreyhoundConfig greyhoundConfig = GreyhoundConfig(
  appName: 'Greyhound Markdown',
  logoAsset: 'assets/images/greyhound_markdown_logo.png',
  themeSeed: Colors.teal,
  sourceUrl:
      'https://github.com/MattiaPispisa/crdt/tree/main/apps/greyhound_markdown',
  exportPrefix: 'greyhound',
  exportLinkColor: Color(0xFF00695C),
  exportDarkLinkColor: Color(0xFF4DB6AC),
  tagline: LocalizedText(
    en: 'A real-time collaborative Markdown editor built on crdt_lf.',
    de:
        'Ein Markdown-Editor für die Zusammenarbeit in Echtzeit, auf Basis '
        'von crdt_lf.',
    es:
        'Un editor de Markdown colaborativo en tiempo real, creado con '
        'crdt_lf.',
    fr: 'Un éditeur Markdown collaboratif en temps réel, basé sur crdt_lf.',
    it:
        'Un editor Markdown collaborativo in tempo reale, basato su '
        'crdt_lf.',
    pt:
        'Um editor de Markdown colaborativo em tempo real, feito com '
        'crdt_lf.',
  ),
  about: greyhoundAbout,
  welcomeIntro: LocalizedText(
    en: '''
**Greyhound Markdown** is a *real-time collaborative* editor built on
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copy the **room ID** from the
top bar and share it — everyone who joins the room edits the same document live.''',
    de: '''
**Greyhound Markdown** ist ein Editor für die *Zusammenarbeit in Echtzeit*, auf
Basis von [`crdt_lf`](https://mattiapispisa.it/crdt/). Kopiere oben in der
Leiste die **Raum-ID** und teile sie: Wer dem Raum beitritt, schreibt live mit
dir am selben Dokument.''',
    es: '''
**Greyhound Markdown** es un editor *colaborativo en tiempo real* creado con
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia el **ID de la sala** desde la
barra superior y compártelo: quien entre en la sala escribirá contigo en el
mismo documento.''',
    fr: '''
**Greyhound Markdown** est un éditeur *collaboratif en temps réel* basé sur
[`crdt_lf`](https://mattiapispisa.it/crdt/). Dans la barre du haut, copiez
l’**ID du salon** et partagez-le : toutes les personnes qui rejoignent le salon
écrivent avec vous dans le même document.''',
    it: '''
**Greyhound Markdown** è un editor *collaborativo in tempo reale* basato su
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia l’**ID della stanza** dalla
barra in alto e condividilo: chi entra nella stanza scrive insieme a te sullo
stesso documento.''',
    pt: '''
**Greyhound Markdown** é um editor *colaborativo em tempo real* feito com
[`crdt_lf`](https://mattiapispisa.it/crdt/). Na barra superior, copie o
**ID da sala** e compartilhe: quem entrar na sala vai escrever com você no mesmo
documento.''',
  ),
  deleteRoomNotice: LocalizedText(
    en:
        'This deletes the copy on this device. The copy on the server is '
        'not deleted: it comes back when you open the room again.',
    de:
        'Die Kopie auf diesem Gerät wird gelöscht. Die auf dem Server bleibt '
        'erhalten: Sie ist wieder da, wenn du den Raum erneut öffnest.',
    es:
        'Se eliminará la copia de este dispositivo. La del servidor se '
        'conserva: la recuperarás cuando vuelvas a abrir la sala.',
    fr:
        'La copie enregistrée sur cet appareil sera supprimée. Celle du '
        'serveur est conservée : vous la retrouverez en rouvrant le salon.',
    it:
        'La copia su questo dispositivo verrà eliminata. Quella sul server '
        'resta: la ritroverai quando riaprirai la stanza.',
    pt:
        'A cópia salva neste dispositivo será excluída. A do servidor será '
        'mantida: você vai encontrá-la de novo quando reabrir a sala.',
  ),
  settingsKey: 'UserSettings',
  openRoomStorage: CRDTHive.open,
  createClient: _createRelayClient,
  onRoomDeleted: _onRoomDeleted,
  serverDescription: 'relay server at $kServerUrl',
);

/// WebSocket endpoint of the relay server.
///
/// Override at build time with
/// `--dart-define=GREYHOUND_WS=wss://your-worker.example.com`.
const String kServerUrl = String.fromEnvironment(
  'GREYHOUND_WS',
  defaultValue: 'ws://localhost:8787',
);

/// The WebSocket URL of a room on the relay server.
///
/// Appends the `/room/<id>` path and normalizes http(s) schemes to ws(s).
String roomUrl(String serverUrl, String roomId) {
  final uri = Uri.parse('$serverUrl/room/$roomId');
  return uri
      .replace(
        scheme: switch (uri.scheme) {
          'https' => 'wss',
          'http' => 'ws',
          _ => uri.scheme,
        },
      )
      .toString();
}

// The app keeps nothing of a room beside its storage.
Future<void> _onRoomDeleted(String roomId) async {}

CRDTSyncClient _createRelayClient(
  CRDTDocument document,
  List<ClientSyncPlugin> plugins,
) {
  final url = roomUrl(kServerUrl, document.documentId);
  loggerFor(LogScope.sync).info('Relay client created for $url');
  return WebSocketRelayClient(
    url: url,
    document: document,
    author: document.peerId,
    plugins: plugins,
  );
}
