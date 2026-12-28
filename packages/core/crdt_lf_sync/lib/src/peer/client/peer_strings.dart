// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:crdt_lf_sync/src/common/common/protocol.dart';
import 'package:meta/meta.dart';

/// The strings of the faults of the peer-to-peer mode, and of the errors a peer
/// sends.
@internal
abstract final class PeerStrings {
  static const authenticate = 'authenticate the peer';
  static const prepareHello = 'prepare the hello and its credentials';
  static const checkPeer = 'check the peer of a link';
  static const readFrame = 'read a frame from the peer';
  static const handleMessage = 'handle a message of the peer';
  static const peerError = 'The peer reported an error';
  static const importState = 'Could not import the state the peer sent';
  static const prepareState = 'Could not prepare the state for the peer';
  static const localHelloTooLarge =
      'The hello of this peer is larger than the maxMessageSize of the '
      'other one: raise its maxMessageSize';
  static const concurrentSnapshot =
      'The peer holds a snapshot concurrent with this one: a '
      'document synced peer to peer must not prune its history';
  static const handshakeTimeout = '[PeerLink] the handshake timed out';
  static const notAPeerMessage = '[PeerLink] the frame is not a peer message';
  static const silent =
      '[PeerLink] nothing received for longer than the ping timeout';

  /// How a string names [peer], `null` while it is unknown.
  static String label(Object? peer) =>
      peer == null ? 'the peer' : 'the peer $peer';

  static String connectionLost(String label) =>
      'The connection to $label was lost';

  static String notOpened(String label) => 'The link to $label did not open';

  static String closedBeforeOpen(String label) =>
      'The connection to $label closed before the link opened';

  static String encodeFor(String label, Object type) =>
      'encode a message of type $type for $label';

  static String sendFailed(String label) => 'Could not send to $label';

  static String newerProtocol(String label) =>
      '$label speaks a newer protocol version';

  static String refusedBy(String label) => '$label refused this peer';

  static String refused(String label) => 'Refused $label';

  static String dialFailed(Object peer) => 'The dial of the peer $peer failed';

  static String dialTimeout(Object peer) =>
      '[TransportPeerClient] dial of $peer timed out';

  static String applyChange(Object changeId) =>
      'Could not apply change $changeId from the peer';

  static String encodeChange(Object changeId) =>
      'Could not encode change $changeId for the peer';

  static String remoteHelloTooLarge(int max) =>
      'The hello of the peer is larger than maxMessageSize '
      '($max bytes): raise maxMessageSize';

  static String remoteLimit(int? max) =>
      'The peer takes messages up to $max bytes: raise its maxMessageSize';

  static String oversized(String item, int bytes) =>
      '[PeerSyncManager] $item needs $bytes bytes';

  static String wrongPeer(Object expected, Object actual) =>
      '[PeerLink] the connection of $expected carries the peer $actual';

  static String helloRefused(Object localPeer, int max) =>
      'The hello is larger than the maxMessageSize of $localPeer, $max bytes.';

  static String protocolMismatch(int version) =>
      'The peer speaks protocol version $version, '
      'this peer speaks ${Protocol.protocolVersion}.';

  static String otherDocument(String local, String remote) =>
      'This peer syncs $local, not $remote.';

  static String samePeerId(Object peer) => 'Both peers have the peer id $peer.';

  static String connectionFor(Object peer) =>
      'This connection is for the peer $peer.';

  static String peerRefused(Object peer) => 'The peer $peer was refused.';

  static String unsupportedPeer(Iterable<Object> missing) =>
      'The peer cannot read what this document holds: ${missing.join(', ')}.';

  static String snapshotsConcurrent(Object localPeer, Object? remotePeer) =>
      'The snapshots of $localPeer and $remotePeer are concurrent.';
}
