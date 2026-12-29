/** The message codes of the relay protocol, as a client knows them. */
export const MessageType = {
  ping: 5,
  pong: 6,
  error: 7,
  relayHello: 20,
  relayWelcome: 21,
  relayPush: 22,
  relayAck: 23,
  relayChanges: 24,
  relaySnapshotUpload: 25,
  relayStateRequest: 26,
  awarenessUpdate: 100,
  awarenessQuery: 101,
  awarenessState: 102,
} as const;
