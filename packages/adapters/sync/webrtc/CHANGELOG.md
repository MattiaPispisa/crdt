## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_webrtc_sync-v0.1.0/packages/adapters/sync/webrtc)

**Date:** --

### Initial Release

- Peer-to-peer sync of `crdt_lf` documents over WebRTC: `WebRtcPeerClient` syncs a document with the
  peers of its room, also inside a `CRDTReplica`. See [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- Client plugins in `WebRtcPeerClient` (`plugins`), such as `ClientAwarenessPlugin`, with no server
  plugin. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `signalingPingInterval`, `signalingPingTimeout` and `signalingRefusal` for the connection to the
  signaling server. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `WebSocketSignalingServer` (`signaling_server.dart`, `dart:io`): the signaling server, with `maxPeers`
  and `authorize`. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `WebRtcPeerConnector` and `DataChannelConnection`: the WebRTC parts, to put a `TransportPeerClient` on
  a signaling channel of your own. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `WebRtcPeerClient.faults` reports the errors of WebRTC, of the signaling and of the peers, with the
  WebSocket close code. See [Faults](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#faults-every-error-of-a-client).
