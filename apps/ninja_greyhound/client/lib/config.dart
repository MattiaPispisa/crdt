// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:crdt_webrtc_sync/crdt_webrtc_sync.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' show createPeerConnection;
import 'package:greyhound_core/greyhound_core.dart';

/// The Ninja Greyhound app: a Hive storage and a peer-to-peer client.
const GreyhoundConfig ninjaConfig = GreyhoundConfig(
  appName: 'Ninja Greyhound',
  logoAsset: 'assets/images/ninja_greyhound_logo.png',
  themeSeed: Color(0xFF2C3E6B),
  sourceUrl:
      'https://github.com/MattiaPispisa/crdt/tree/main/apps/ninja_greyhound',
  exportPrefix: 'ninja',
  // The primary colors of the light and the dark theme of the seed.
  exportLinkColor: Color(0xFF485D92),
  exportDarkLinkColor: Color(0xFFB2C5FF),
  tagline: LocalizedText(
    en: 'A real-time peer-to-peer markdown editor built on crdt_lf.',
    de:
        'Ein Peer-to-Peer-Markdown-Editor in Echtzeit, gebaut auf '
        'crdt_lf.',
    es:
        'Un editor de markdown entre pares en tiempo real, creado con '
        'crdt_lf.',
    fr: 'Un éditeur markdown pair à pair en temps réel, basé sur crdt_lf.',
    it:
        'Un editor markdown peer-to-peer in tempo reale, costruito su '
        'crdt_lf.',
    pt:
        'Um editor de markdown ponto a ponto em tempo real, feito com '
        'crdt_lf.',
  ),
  welcomeIntro: LocalizedText(
    en: '''
**Ninja Greyhound** is a *peer-to-peer* collaborative editor built on
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copy the **room id** from the top
bar and share it: everyone in the room edits the same document live.

No account, and no document on a server: each device keeps its own copy, and
two people sync only while both are online. The people in a room see each
other's IP address. The signaling server, which introduces them, sees the room
id, the peer ids and the IP addresses. The STUN server sees your IP address.''',
    de: '''
**Ninja Greyhound** ist ein kollaborativer *Peer-to-Peer*-Editor, gebaut auf
[`crdt_lf`](https://mattiapispisa.it/crdt/). Kopiere die **Raum-ID** aus der
oberen Leiste und teile sie: Alle im Raum bearbeiten dasselbe Dokument live.

Kein Konto und kein Dokument auf einem Server: Jedes Gerät behält seine eigene
Kopie, und zwei Personen synchronisieren nur, solange beide online sind. Die
Personen in einem Raum sehen die IP-Adresse der anderen. Der Signaling-Server,
der sie einander vorstellt, sieht die Raum-ID, die Peer-IDs und die
IP-Adressen. Der STUN-Server sieht deine IP-Adresse.''',
    es: '''
**Ninja Greyhound** es un editor colaborativo *entre pares* creado con
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia el **ID de la sala** de la
barra superior y compártelo: todos en la sala editan el mismo documento en
directo.

Sin cuenta y sin ningún documento en un servidor: cada dispositivo guarda su
propia copia, y dos personas sincronizan solo mientras las dos están
conectadas. Las personas de una sala ven la dirección IP de las demás. El
servidor de señalización, que las presenta, ve el ID de la sala, los ID de los
pares y las direcciones IP. El servidor STUN ve tu dirección IP.''',
    fr: '''
**Ninja Greyhound** est un éditeur collaboratif *pair à pair* basé sur
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copiez l’**identifiant du salon**
dans la barre du haut et partagez-le : tout le monde dans le salon modifie le
même document en direct.

Aucun compte et aucun document sur un serveur : chaque appareil garde sa propre
copie, et deux personnes se synchronisent seulement quand elles sont toutes
deux en ligne. Les personnes d’un salon voient l’adresse IP des autres. Le
serveur de signalisation, qui les met en relation, voit l’identifiant du salon,
les identifiants des pairs et les adresses IP. Le serveur STUN voit votre
adresse IP.''',
    it: '''
**Ninja Greyhound** è un editor collaborativo *peer-to-peer* costruito su
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia l’**ID della stanza** dalla
barra in alto e condividilo: tutti nella stanza scrivono sullo stesso
documento, dal vivo.

Nessun account e nessun documento su un server: ogni dispositivo tiene la sua
copia, e due persone si sincronizzano solo quando sono entrambe online. Chi è
in una stanza vede l’indirizzo IP degli altri. Il server di signaling, che li
mette in contatto, vede l’ID della stanza, gli ID dei peer e gli indirizzi IP.
Il server STUN vede il tuo indirizzo IP.''',
    pt: '''
**Ninja Greyhound** é um editor colaborativo *ponto a ponto* feito com
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copie o **ID da sala** na barra
superior e compartilhe: todos na sala editam o mesmo documento ao vivo.

Sem conta e sem nenhum documento em um servidor: cada dispositivo guarda a sua
própria cópia, e duas pessoas sincronizam apenas enquanto as duas estão online.
As pessoas de uma sala veem o endereço IP umas das outras. O servidor de
sinalização, que as apresenta, vê o ID da sala, os ID dos pares e os endereços
IP. O servidor STUN vê o seu endereço IP.''',
  ),
  deleteRoomNotice: LocalizedText(
    en:
        'The copy on this device is deleted, and it may be the only one. The '
        'copies on the devices of the other peers stay.',
    de:
        'Die Kopie auf diesem Gerät wird gelöscht, und sie ist vielleicht die '
        'einzige. Die Kopien auf den Geräten der anderen Peers bleiben.',
    es:
        'La copia en este dispositivo se elimina, y puede que sea la única. '
        'Las copias en los dispositivos de los otros pares se conservan.',
    fr:
        'La copie sur cet appareil est supprimée, et c’est peut-être la seule. '
        'Les copies sur les appareils des autres pairs restent.',
    it:
        'La copia su questo dispositivo viene eliminata, e potrebbe essere '
        'l’unica. Le copie sui dispositivi degli altri peer restano.',
    pt:
        'A cópia neste dispositivo é excluída, e pode ser a única. As cópias '
        'nos dispositivos dos outros pares permanecem.',
  ),
  settingsKey: 'NinjaUserSettings',
  openRoomStorage: _openRoomStorage,
  createClient: _createPeerClient,
  onRoomDeleted: _onRoomDeleted,
  serverDescription: 'signaling server at $kSignalingUrl',
);

/// WebSocket endpoint of the signaling server.
///
/// Override at build time with
/// `--dart-define=NINJA_SIGNALING=wss://your-worker.example.com`.
const String kSignalingUrl = String.fromEnvironment(
  'NINJA_SIGNALING',
  defaultValue: 'ws://localhost:8788',
);

/// How often the signaling server is pinged.
const Duration kSignalingPingInterval = Duration(seconds: 60);

/// The silence after which the signaling connection counts as lost.
const Duration kSignalingPingTimeout = Duration(seconds: 150);

/// The WebSocket URL of a room on the signaling server.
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

// Every name is its own: on the web both greyhound apps share one origin.
Future<CRDTStorageBackend> _openRoomStorage() => CRDTHive.open(
  changesBoxName: 'ninja_changes',
  snapshotsBoxName: 'ninja_snapshots',
  peerIdsBoxName: 'ninja_peer_ids',
  registryBoxName: 'ninja_documents',
);

// The app keeps nothing of a room beside its storage.
Future<void> _onRoomDeleted(String roomId) async {}

CRDTSyncClient _createPeerClient(
  CRDTDocument document,
  List<ClientSyncPlugin> plugins,
) {
  final url = roomUrl(kSignalingUrl, document.documentId);
  loggerFor(LogScope.sync).info('Peer client created for $url');
  return WebRtcPeerClient(
    url: url,
    document: document,
    createPeerConnection: createPeerConnection,
    plugins: plugins,
    signalingPingInterval: kSignalingPingInterval,
    signalingPingTimeout: kSignalingPingTimeout,
  );
}
