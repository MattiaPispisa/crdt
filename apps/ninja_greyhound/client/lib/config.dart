// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_hive/crdt_lf_hive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:greyhound_core/greyhound_core.dart';

import 'package:ninja_greyhound_client/about/about.dart';
import 'package:ninja_greyhound_client/room_access.dart';
import 'package:ninja_greyhound_client/sentry_handler.dart';

export 'package:ninja_greyhound_client/room_access.dart';

final NinjaRoomAccess _access = NinjaRoomAccess();

/// The Ninja Greyhound app: a Hive storage, and a peer-to-peer client that
/// needs the password of the room.
final GreyhoundConfig ninjaConfig = GreyhoundConfig(
  appName: 'Ninja Greyhound',
  logoAsset: 'assets/images/ninja_greyhound_logo.png',
  themeSeed: const Color(0xFF2C3E6B),
  sourceUrl:
      'https://github.com/MattiaPispisa/crdt/tree/main/apps/ninja_greyhound',
  exportPrefix: 'ninja',
  // The primary colors of the light and the dark theme of the seed.
  exportLinkColor: const Color(0xFF485D92),
  exportDarkLinkColor: const Color(0xFFB2C5FF),
  tagline: const LocalizedText(
    en: 'Write documents together, device to device. Built on crdt_lf.',
    de:
        'Schreibt gemeinsam an Dokumenten, direkt von Gerät zu Gerät. '
        'Auf Basis von crdt_lf.',
    es:
        'Escribe documentos con otras personas, de dispositivo a '
        'dispositivo. Creado con crdt_lf.',
    fr:
        'Écrivez des documents à plusieurs, d’appareil à appareil. Basé sur '
        'crdt_lf.',
    it:
        'Scrivi documenti con altri, da dispositivo a dispositivo. Basato '
        'su crdt_lf.',
    pt:
        'Escreva documentos com outras pessoas, de dispositivo para '
        'dispositivo. Feito com crdt_lf.',
  ),
  about: ninjaAbout,
  welcomeIntro: const LocalizedText(
    en: '''
**Ninja Greyhound** is a *peer-to-peer* collaborative editor built on
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copy the **invite link** from the
top bar and send it: it contains the password, so anyone who has it can join
the room. Everyone in the room edits the same document live.

There are no accounts, and no documents on a server: each device keeps its own
copy, and two people sync only while both are online. The people in a room can
see each other’s IP addresses. The signaling server, which puts them in touch,
sees the room ID, the peer IDs, the IP addresses and a code made from the
password. The STUN server sees your IP address.''',
    de: '''
**Ninja Greyhound** ist ein *Peer-to-Peer*-Editor für die Zusammenarbeit in
Echtzeit, auf Basis von [`crdt_lf`](https://mattiapispisa.it/crdt/). Kopiere
oben in der Leiste den **Einladungslink** und verschicke ihn: Er enthält das
Passwort. Wer ihn hat, kann also dem Raum beitreten. Dort schreiben alle live am
selben Dokument.

Du brauchst kein Konto, und deine Dokumente liegen auf keinem Server: Jedes
Gerät behält seine eigene Kopie, und zwei Personen tauschen ihre Änderungen nur
aus, solange beide online sind. Wer in einem Raum ist, kann die IP-Adressen der
anderen sehen. Der Signaling-Server, der die Verbindung vermittelt, sieht die
Raum-ID, die Peer-IDs, die IP-Adressen und einen aus dem Passwort berechneten
Code. Der STUN-Server sieht deine IP-Adresse.''',
    es: '''
**Ninja Greyhound** es un editor colaborativo *peer-to-peer* creado con
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia el **enlace de invitación**
desde la barra superior y envíalo a quien quieras: contiene la contraseña, así
que cualquiera que lo tenga puede entrar en la sala. Una vez dentro, todos
escriben en el mismo documento, en tiempo real.

No hace falta tener una cuenta, y ningún documento se guarda en un servidor:
cada dispositivo conserva su propia copia, y los cambios solo pasan de una
persona a otra mientras las dos están conectadas. Quienes están en una sala
pueden ver las direcciones IP de los demás. El servidor de señalización, que
pone en contacto a las personas, ve el ID de la sala, los ID de los peers, las
direcciones IP y un código calculado a partir de la contraseña. El servidor STUN
ve tu dirección IP.''',
    fr: '''
**Ninja Greyhound** est un éditeur collaboratif *pair à pair* basé sur
[`crdt_lf`](https://mattiapispisa.it/crdt/). Dans la barre du haut, copiez
le **lien d’invitation** et envoyez-le à qui vous voulez. Il contient le mot de
passe : toute personne qui a ce lien peut donc rejoindre le salon. Une fois dans
le salon, tout le monde écrit dans le même document, en temps réel.

Pas besoin de compte, et aucun document n’est enregistré sur un serveur : chaque
appareil garde sa propre copie, et les modifications ne passent d’une personne à
l’autre que lorsque les deux sont en ligne. Les personnes présentes dans un
salon peuvent voir l’adresse IP des autres. Le serveur de signalisation, qui les
met en relation, voit l’ID du salon, les ID des pairs, les adresses IP et un
code calculé à partir du mot de passe. Le serveur STUN voit votre adresse
IP.''',
    it: '''
**Ninja Greyhound** è un editor collaborativo *peer-to-peer* basato su
[`crdt_lf`](https://mattiapispisa.it/crdt/). Copia il **link d’invito** dalla
barra in alto e mandalo a chi vuoi: contiene la password, quindi chiunque lo
abbia può entrare nella stanza. Una volta dentro, si scrive tutti insieme sullo
stesso documento, in tempo reale.

Non serve un account, e nessun documento viene salvato su un server: ogni
dispositivo conserva la propria copia, e le modifiche passano da una persona
all’altra solo quando sono entrambe online. Chi è in una stanza vede gli
indirizzi IP degli altri. Il server di signaling, che mette in contatto le
persone, vede l’ID della stanza, gli ID dei peer, gli indirizzi IP e un codice
ricavato dalla password. Il server STUN vede il tuo indirizzo IP.''',
    pt: '''
**Ninja Greyhound** é um editor colaborativo *peer-to-peer* feito com
[`crdt_lf`](https://mattiapispisa.it/crdt/). Na barra superior, copie o
**link de convite** e envie para quem quiser: ele contém a senha, então qualquer
pessoa que tiver o link pode entrar na sala. Lá dentro, todos escrevem no mesmo
documento, em tempo real.

Não é preciso criar uma conta, e nenhum documento fica em um servidor: cada
dispositivo guarda a própria cópia, e as alterações só passam de uma pessoa para
outra enquanto as duas estão online. Quem está em uma sala pode ver o endereço
IP dos outros. O servidor de sinalização, que põe as pessoas em contato, vê o ID
da sala, os IDs dos peers, os endereços IP e um código calculado a partir da
senha. O servidor STUN vê o seu endereço IP.''',
  ),
  deleteRoomNotice: const LocalizedText(
    en:
        'This deletes the copy on this device, which may be the only one. '
        'Copies on other people’s devices are not deleted.',
    de:
        'Die Kopie auf diesem Gerät wird gelöscht. Vielleicht ist sie die '
        'einzige. Kopien auf den Geräten anderer Personen bleiben erhalten.',
    es:
        'Se eliminará la copia de este dispositivo, que podría ser la única. '
        'Las copias de los demás se conservan.',
    fr:
        'La copie enregistrée sur cet appareil, qui est peut-être la seule, '
        'sera supprimée. Celles des autres personnes sont conservées.',
    it:
        'La copia su questo dispositivo, che potrebbe essere l’unica, verrà '
        'eliminata. Quelle sui dispositivi degli altri restano.',
    pt:
        'A cópia salva neste dispositivo será excluída, e talvez ela seja a '
        'única. As cópias nos dispositivos das outras pessoas serão mantidas.',
  ),
  settingsKey: 'NinjaUserSettings',
  openRoomStorage: _openRoomStorage,
  access: _access,
  onRoomDeleted: _access.forgetKey,
  serverDescription: 'signaling server at $kSignalingUrl',
  privacyUrl: '${kAppUrl}privacy.html',
  errorReportHandler: createSentryHandler(
    isRelease: kReleaseMode,
    dsn: const String.fromEnvironment('NINJA_SENTRY_DSN'),
  ),
);

// Every name is its own: on the web both greyhound apps share one origin.
Future<CRDTStorageBackend> _openRoomStorage() => CRDTHive.open(
  changesBoxName: 'ninja_changes',
  snapshotsBoxName: 'ninja_snapshots',
  peerIdsBoxName: 'ninja_peer_ids',
  registryBoxName: 'ninja_documents',
);
