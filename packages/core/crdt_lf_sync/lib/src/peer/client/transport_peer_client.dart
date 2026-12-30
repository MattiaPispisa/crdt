// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'dart:async';

import 'package:clock/clock.dart';
import 'package:crdt_lf/crdt_lf.dart';
import 'package:crdt_lf_sync/src/common/client/incompatibility.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_client.dart';
import 'package:crdt_lf_sync/src/common/client/plugin_guard.dart';
import 'package:crdt_lf_sync/src/common/client/status.dart';
import 'package:crdt_lf_sync/src/common/client/sync_fault.dart';
import 'package:crdt_lf_sync/src/common/common/common.dart';
import 'package:crdt_lf_sync/src/common/common/frame_fragment.dart';
import 'package:crdt_lf_sync/src/common/common/utils.dart';
import 'package:crdt_lf_sync/src/common/plugin/client.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_authenticator.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_connector.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_link.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_link_observer.dart';
import 'package:crdt_lf_sync/src/peer/client/peer_strings.dart';
import 'package:crdt_lf_sync/src/peer/common/common.dart';
import 'package:crdt_lf_sync/src/peer/signaling/client/signaling_channel.dart';

/// The link to one remote peer, and the dials toward it.
class _PeerSlot {
  PeerLink? link;

  // An accepted connection that replaces [link] once it opens with the
  // right peer.
  PeerLink? incoming;
  Timer? redial;
  int attempts = 0;

  // Bumped by every new dial or accepted connection: a dial that resolves
  // after it is stale.
  int generation = 0;

  Iterable<PeerLink> get openLinks => [link, incoming]
      .nonNulls
      .where((link) => link.state == PeerLinkState.open);
}

/// Syncs a [CRDTDocument] peer to peer with the other peers of its room.
///
/// Joins the room [document]'s `documentId` as [document]'s `peerId`
/// through a [SignalingChannel], and keeps one [PeerLink] with each other
/// peer, over the connections a [PeerConnector] opens. Of two peers, the one
/// with the lower `PeerId` dials, and dials again while the other is in the
/// room. See
/// [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer).
class TransportPeerClient implements PluginClient {
  /// Syncs [document] through [signaling] and [connector], which it owns.
  ///
  /// The other parameters go to each [PeerLink]. A dial that takes longer
  /// than [dialTimeout] fails. Redials wait an exponential backoff from
  /// [reconnectBaseDelay] to [reconnectMaxDelay], plus [reconnectJitter].
  ///
  /// The [plugins] are attached to this client, which disposes them. They are
  /// told when this peer joins and leaves the signaling room, and get only
  /// plugin messages, with no word on which peer sent them. One that
  /// implements [PeerLinkObserver] also hears the links.
  ///
  /// {@macro sync_limits}
  TransportPeerClient({
    required this.document,
    required SignalingChannel signaling,
    required PeerConnector connector,
    PeerAuthenticator? authenticator,
    DocumentCapabilities? capabilities,
    Compressor? compressor,
    Duration? handshakeTimeout,
    Duration? pingInterval,
    Duration? pingTimeout,
    Duration? dialTimeout,
    Duration? reconnectBaseDelay,
    Duration? reconnectMaxDelay,
    Duration? reconnectJitter,
    int? maxBufferSize,
    int? maxFrameSize,
    int? maxMessageSize,
    List<ClientSyncPlugin>? plugins,
  })  : plugins = List.unmodifiable(plugins ?? const <ClientSyncPlugin>[]),
        _signaling = signaling,
        _connector = connector,
        _authenticator = authenticator,
        _capabilities = capabilities,
        _compressor = compressor,
        _handshakeTimeout = handshakeTimeout,
        _pingInterval = pingInterval,
        _pingTimeout = pingTimeout,
        _dialTimeout = dialTimeout ?? PeerProtocol.dialTimeout,
        _reconnectBaseDelay =
            reconnectBaseDelay ?? PeerProtocol.reconnectBaseDelay,
        _reconnectMaxDelay =
            reconnectMaxDelay ?? PeerProtocol.reconnectMaxDelay,
        _reconnectJitter = reconnectJitter ?? PeerProtocol.reconnectJitter,
        _maxBufferSize = maxBufferSize,
        _maxFrameSize = maxFrameSize,
        _maxMessageSize = maxMessageSize,
        _slots = {},
        _present = {},
        _linked = {},
        _announced = {},
        _status = StreamController<ConnectionStatus>.broadcast(),
        _faults = StreamController<SyncFault>.broadcast(),
        _peers = StreamController<Set<PeerId>>.broadcast() {
    FrameFragmenter.checkMaxFrameSize(maxFrameSize ?? Protocol.maxFrameSize);
    attachPlugins(this, this.plugins);
  }

  @override
  final CRDTDocument document;

  /// The plugins of this client.
  final List<ClientSyncPlugin> plugins;

  final SignalingChannel _signaling;
  final PeerConnector _connector;
  final PeerAuthenticator? _authenticator;
  final DocumentCapabilities? _capabilities;
  final Compressor? _compressor;
  final Duration? _handshakeTimeout;
  final Duration? _pingInterval;
  final Duration? _pingTimeout;
  final Duration _dialTimeout;
  final Duration _reconnectBaseDelay;
  final Duration _reconnectMaxDelay;
  final Duration _reconnectJitter;
  final int? _maxBufferSize;
  final int? _maxFrameSize;
  final int? _maxMessageSize;
  final Map<PeerId, _PeerSlot> _slots;

  // The other peers in the room, as the signaling events told.
  final Set<PeerId> _present;
  Set<PeerId> _linked;

  // The peers the plugins know as connected.
  final Set<PeerId> _announced;
  final StreamController<ConnectionStatus> _status;
  final StreamController<SyncFault> _faults;
  final StreamController<Set<PeerId>> _peers;

  ConnectionStatus _statusValue = ConnectionStatus.disconnected;
  SyncFault? _lastFault;
  SyncIncompatibility? _incompatibility;
  bool _wantsConnection = false;
  bool _disposed = false;
  bool _pluginsDisposed = false;
  Future<void>? _leaving;
  StreamSubscription<SignalingPeerEvent>? _peerEventsSubscription;
  StreamSubscription<ConnectionStatus>? _statusSubscription;
  StreamSubscription<SyncFault>? _faultsSubscription;
  StreamSubscription<SyncFault>? _connectorFaultsSubscription;
  StreamSubscription<IncomingPeerConnection>? _incomingSubscription;

  @override
  String get sessionId => document.peerId.toString();

  @override
  ConnectionStatus get connectionStatusValue => _statusValue;

  /// [ConnectionStatus.connected] once in the room, also when alone.
  @override
  Stream<ConnectionStatus> get connectionStatus => _status.stream;

  @override
  Stream<SyncFault> get faults => _faults.stream;

  @override
  SyncFault? get lastFault => _lastFault;

  /// Set when a peer or the signaling host refused this build: this peer
  /// must update. Links with other peers keep syncing.
  @override
  SyncIncompatibility? get incompatibility => _incompatibility;

  /// The error that refused a join of the room or ended the membership;
  /// `null` while none. It stays set until the next [connect].
  ///
  /// After `JOIN_REFUSED` or `PEER_REPLACED` the client stops joining.
  /// `ROOM_FULL` is retried.
  ErrorMessage? get signalingRefusal => _signaling.refusal;

  /// The peers with an open link.
  Set<PeerId> get peersValue => Set.unmodifiable(_linked);

  /// The changes of [peersValue].
  Stream<Set<PeerId>> get peers => _peers.stream;

  /// Joins the room; `true` once in it.
  ///
  /// It can return `false` while the peers it already knows are still dialed.
  ///
  /// Throws a [StateError] after [dispose].
  @override
  Future<bool> connect() async {
    if (_disposed) {
      throw StateError('[TransportPeerClient] is disposed.');
    }
    _wantsConnection = true;
    _listen();

    // A disconnect still leaving would undo this join.
    final leaving = _leaving;
    if (leaving != null) {
      await leaving;
    }
    if (!_wantsConnection) {
      return false;
    }

    final joined = await _signaling.join(
      room: document.documentId,
      peerId: document.peerId,
    );
    if (_disposed) {
      return false;
    }
    _setStatus(_signaling.connectionStatusValue);
    if (!_wantsConnection) {
      return false;
    }
    _signaling.peers.forEach(_onPeerJoined);
    return joined;
  }

  /// Sends [message] on every open link; does nothing with none.
  @override
  Future<void> sendMessage(Message message) {
    final sends = <Future<void>>[];
    for (final link in [
      for (final slot in _slots.values) ...slot.openLinks,
    ]) {
      final lastFault = link.lastFault;
      sends.add(link.sendMessage(message));
      // The links share their codecs: a message that one cannot encode would
      // fail on each, one fault per link. An encode fault leaves the link open.
      if (link.state == PeerLinkState.open &&
          !identical(link.lastFault, lastFault)) {
        break;
      }
    }
    return Future.wait(sends);
  }

  /// Closes the links and leaves the room. [connect] can run again.
  @override
  Future<void> disconnect() async {
    _wantsConnection = false;
    _present.clear();
    final links = _clearSlots();
    _emitPeers();
    await Future.wait(links.map((link) => link.done));
    // A connect made meanwhile wins.
    if (_disposed || _wantsConnection) {
      return;
    }
    final leaving = _leaving = _signaling.leave();
    try {
      await leaving;
    } finally {
      if (identical(_leaving, leaving)) {
        _leaving = null;
      }
    }
    _setStatus(_signaling.connectionStatusValue);
  }

  /// Closes the links, then the plugins, the connector, the signaling channel
  /// and the streams. A signaling channel that is not connected closes first.
  @override
  void dispose() {
    if (_disposed) {
      return;
    }
    _disposed = true;
    _wantsConnection = false;
    _present.clear();
    final links = _clearSlots();
    _disposePlugins();
    unawaited(_shutDown(links));
  }

  void _disposePlugins() {
    _announceDepartures();
    if (_statusValue.isConnected) {
      _notifyPlugins((plugin) => plugin.onDisconnected());
    }
    _notifyPlugins((plugin) => plugin.dispose());
    _pluginsDisposed = true;
  }

  Future<void> _shutDown(List<PeerLink> links) async {
    unawaited(_peerEventsSubscription?.cancel());
    unawaited(_faultsSubscription?.cancel());
    unawaited(_connectorFaultsSubscription?.cancel());

    // The channel can be telling its status right now: it closes after that.
    Future<void>? closing;
    Future<void> closeSignaling() =>
        closing ??= Future.microtask(() => tryCatchIgnore(_signaling.close));

    // Offline, the channel would join the room again while the links close.
    // Connected, it stays open: the connector may still send through it.
    void closeSignalingIfOffline() {
      if (!_signaling.connectionStatusValue.isConnected) {
        unawaited(_statusSubscription?.cancel());
        unawaited(closeSignaling());
      }
    }

    _statusSubscription?.onData((_) => closeSignalingIfOffline());
    closeSignalingIfOffline();
    await Future.wait(links.map((link) => link.done));
    await _incomingSubscription?.cancel();
    await tryCatchIgnore(_connector.close);
    unawaited(_statusSubscription?.cancel());
    await closeSignaling();
    _emitPeers();
    _setStatus(ConnectionStatus.disconnected);
    await Future.wait([_status.close(), _faults.close(), _peers.close()]);
  }

  void _listen() {
    _peerEventsSubscription ??= _signaling.peerEvents.listen((event) {
      switch (event.type) {
        case SignalingPeerEventType.joined:
          _onPeerJoined(event.peerId);
        case SignalingPeerEventType.left:
          _onPeerLeft(event.peerId);
      }
    });
    _statusSubscription ??= _signaling.connectionStatus.listen(_setStatus);
    _faultsSubscription ??= _signaling.faults.listen(_forwardFault);
    _connectorFaultsSubscription ??= _connector.faults.listen(_forwardFault);
    _incomingSubscription ??= _connector.incoming.listen(_onIncoming);
  }

  /// Whether this peer dials [peer]: the lower `PeerId` dials.
  bool _dials(PeerId peer) => document.peerId.compareTo(peer) < 0;

  void _onPeerJoined(PeerId peer) {
    if (!_wantsConnection || !_present.add(peer)) {
      return;
    }
    if (!_dials(peer)) {
      return;
    }

    // A link still open belongs to the peer's earlier stay in the room: it
    // may be dead on the other side.
    final slot = _slots.putIfAbsent(peer, _PeerSlot.new)..attempts = 0;
    _replaceLink(slot);
    if (_present.contains(peer)) {
      unawaited(_dial(peer, slot));
    }
  }

  void _onPeerLeft(PeerId peer) {
    _present.remove(peer);
    final slot = _slots[peer];
    if (slot == null) {
      return;
    }
    slot
      ..redial?.cancel()
      ..redial = null;
    _dropIfIdle(peer, slot);
  }

  void _onIncoming(IncomingPeerConnection incoming) {
    final peer = incoming.peerId;
    // The lower peer dials: a connection from a higher one is the other half
    // of a race this peer wins.
    if (!_wantsConnection || peer == document.peerId || _dials(peer)) {
      unawaited(tryCatchIgnore(incoming.connection.close));
      return;
    }

    // The newest connection wins once it opens: the peer dials again only
    // once its own link is gone, and a stale connection must not close a
    // healthy link.
    final slot = _slots.putIfAbsent(peer, _PeerSlot.new);
    final previous = slot.incoming;
    if (previous != null) {
      unawaited(previous.close());
    }
    _attach(peer, slot, incoming.connection, incoming: true);
  }

  /// Closes the link of [slot], if any, and makes pending dials stale.
  void _replaceLink(_PeerSlot slot) {
    slot
      ..generation += 1
      ..redial?.cancel()
      ..redial = null;
    final old = slot.link;
    slot.link = null;
    if (old != null) {
      unawaited(old.close());
      _emitPeers();
    }
  }

  Future<void> _dial(PeerId peer, _PeerSlot slot) async {
    final generation = ++slot.generation;

    final TransportConnection connection;
    try {
      final dial = _connector.dial(peer);
      connection = await dial.timeout(
        _dialTimeout,
        onTimeout: () {
          // The dial may still complete: its connection is not wanted.
          unawaited(
            dial.then(
              (unwanted) => tryCatchIgnore(unwanted.close),
              onError: (_) {},
            ),
          );
          throw TimeoutException(
            PeerStrings.dialTimeout(peer),
            _dialTimeout,
          );
        },
      );
    } catch (error, stackTrace) {
      if (generation == slot.generation) {
        // With the signaling down every dial fails, for a cause already told.
        if (_signaling.connectionStatusValue.isConnected) {
          _reportFault(
            SyncFault(
              reason: PeerStrings.dialFailed(peer),
              error: error,
              stackTrace: stackTrace,
              kind: SyncFaultKind.connection,
            ),
          );
        }
        _scheduleRedial(peer, slot);
      }
      return;
    }

    if (generation != slot.generation) {
      await tryCatchIgnore(connection.close);
      return;
    }
    _attach(peer, slot, connection);
  }

  void _attach(
    PeerId peer,
    _PeerSlot slot,
    TransportConnection connection, {
    bool incoming = false,
  }) {
    final link = PeerLink(
      connection: connection,
      document: document,
      expectedPeer: peer,
      authenticator: _authenticator,
      capabilities: _capabilities,
      compressor: _compressor,
      handshakeTimeout: _handshakeTimeout,
      pingInterval: _pingInterval,
      pingTimeout: _pingTimeout,
      maxBufferSize: _maxBufferSize,
      maxFrameSize: _maxFrameSize,
      maxMessageSize: _maxMessageSize,
      plugins: plugins,
      onOpen: _announce,
    );
    if (incoming) {
      slot.incoming = link;
    } else {
      slot.link = link;
    }
    link.faults.listen(_forwardFault);
    // Runs `open` now: the link must listen to the connection at once.
    unawaited(_run(peer, slot, link));
  }

  Future<void> _run(PeerId peer, _PeerSlot slot, PeerLink link) async {
    final opened = await link.open();
    final openedAt = opened ? clock.now() : null;
    if (opened && (slot.link == link || slot.incoming == link)) {
      if (slot.incoming == link) {
        final old = slot.link;
        slot
          ..link = link
          ..incoming = null;
        if (old != null) {
          unawaited(old.close());
        }
      }
      _emitPeers();
    }

    await link.done;
    _announceDepartures();
    _incompatibility ??= link.incompatibility;
    if (slot.incoming == link) {
      slot.incoming = null;
      return _dropIfIdle(peer, slot);
    }
    if (slot.link != link) {
      return;
    }
    slot.link = null;
    _emitPeers();
    if (openedAt != null &&
        clock.now().difference(openedAt) >= _reconnectMaxDelay) {
      slot.attempts = 0;
    }

    // The same peer would refuse again: wait for it to join again.
    if (link.refusal == null && link.incompatibility == null && _dials(peer)) {
      _scheduleRedial(peer, slot);
    }
    _dropIfIdle(peer, slot);
  }

  /// Forgets [slot] once it has no link and no redial; a dial still running
  /// for it becomes stale.
  void _dropIfIdle(PeerId peer, _PeerSlot slot) {
    if (slot.link != null ||
        slot.incoming != null ||
        slot.redial != null ||
        !identical(_slots[peer], slot)) {
      return;
    }
    slot.generation += 1;
    _slots.remove(peer);
  }

  void _scheduleRedial(PeerId peer, _PeerSlot slot) {
    if (!_wantsConnection || !_present.contains(peer) || slot.redial != null) {
      return;
    }
    final delay = backoffDelay(
      slot.attempts++,
      baseDelay: _reconnectBaseDelay,
      maxDelay: _reconnectMaxDelay,
      jitter: _reconnectJitter,
    );
    // A leave, a new link or a disconnect cancels it.
    slot.redial = Timer(delay, () {
      slot.redial = null;
      unawaited(_dial(peer, slot));
    });
  }

  /// Closes every link and forgets the slots; returns the closed links.
  List<PeerLink> _clearSlots() {
    final links = <PeerLink>[];
    for (final slot in _slots.values) {
      slot
        ..generation += 1
        ..redial?.cancel();
      for (final link in [slot.link, slot.incoming].nonNulls) {
        links.add(link);
        unawaited(link.close());
      }
      slot
        ..link = null
        ..incoming = null;
    }
    _slots.clear();
    return links;
  }

  void _setStatus(ConnectionStatus status) {
    if (status.isUnsupported) {
      final refusal = _signaling.refusal;
      if (refusal != null) {
        _incompatibility ??= SyncIncompatibility(
          code: refusal.code,
          message: refusal.message,
        );
      }
    }
    if (status == _statusValue) {
      return;
    }
    final wasConnected = _statusValue.isConnected;
    _statusValue = status;
    if (!_status.isClosed) {
      _status.add(status);
    }
    if (status.isConnected) {
      _notifyPlugins((plugin) => plugin.onConnected());
    } else if (wasConnected) {
      _notifyPlugins((plugin) => plugin.onDisconnected());
    }
  }

  void _announce(PeerId peer) {
    _announced.add(peer);
    _notifyLinkObservers((observer) => observer.onPeerConnected(peer));
  }

  void _announceDepartures() {
    for (final peer in _announced.toList()) {
      final linked = _slots[peer]?.openLinks.isNotEmpty ?? false;
      if (!linked && _announced.remove(peer)) {
        _notifyLinkObservers((observer) => observer.onPeerDisconnected(peer));
      }
    }
  }

  void _notifyLinkObservers(void Function(PeerLinkObserver observer) notify) {
    _notifyPlugins((plugin) {
      if (plugin case final PeerLinkObserver observer) {
        notify(observer);
      }
    });
  }

  void _notifyPlugins(void Function(ClientSyncPlugin plugin) notify) {
    for (final plugin in plugins) {
      if (_pluginsDisposed) {
        return;
      }
      guardPlugin(plugin, notify, reportFault: _reportFault);
    }
  }

  void _emitPeers() {
    _announceDepartures();
    final linked = {
      for (final MapEntry(key: peer, value: slot) in _slots.entries)
        if (slot.link?.state == PeerLinkState.open) peer,
    };
    if (linked.length == _linked.length && linked.containsAll(_linked)) {
      return;
    }
    _linked = linked;
    _peers.add(Set.unmodifiable(linked));
  }

  /// Reports a [fault] of a link, of the signaling or of the connector, unless
  /// this client is leaving.
  void _forwardFault(SyncFault fault) {
    if (_wantsConnection) {
      _reportFault(fault);
    }
  }

  void _reportFault(SyncFault fault) {
    _lastFault = fault;
    _faults.add(fault);
  }
}
