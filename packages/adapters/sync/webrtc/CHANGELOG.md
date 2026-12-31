## [0.1.0](https://github.com/MattiaPispisa/crdt/tree/crdt_webrtc_sync-v0.1.0/packages/adapters/sync/webrtc)

**Date:** --

### Initial Release

- Peer-to-peer sync of `crdt_lf` documents over WebRTC: `WebRtcPeerClient`, also inside a
  `CRDTReplica`. See [Peer-to-peer](https://mattiapispisa.it/crdt/docs/connectors/sync/peer-to-peer). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `WebSocketSignalingServer` (`signaling_server.dart`, `dart:io`): the signaling server, with
  `maxPeers` and `authorize`. [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `WebRtcPeerClient` takes client plugins, such as `ClientAwarenessPlugin`, and reports every error
  in [`faults`](https://mattiapispisa.it/crdt/docs/connectors/sync/connection#faults-every-error-of-a-client). [225](https://github.com/MattiaPispisa/crdt/issues/225)
- `signalingPingInterval`, `signalingPingTimeout` and `signalingRefusal`, plus `WebRtcPeerConnector`
  and `DataChannelConnection` for a signaling channel of your own. [225](https://github.com/MattiaPispisa/crdt/issues/225)
