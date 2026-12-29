// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:sync_test_infrastructure/sync_test_infrastructure.dart';

import 'utils/reference_transport.dart';

void main() {
  runTransportConnectionConformanceTests(
    name: 'the reference',
    connect: () async => connectPair(ReferenceConnection.new),
  );

  runTransportConnectionConformanceTests(
    name: 'the reference that reports the close and drops late sends',
    reportedCloseCode: 1000,
    sendAfterOwnCloseFails: false,
    sendAfterPeerCloseFails: false,
    connect: () async => connectPair(
      () => ReferenceConnection(
        reportedCloseCode: 1000,
        dropsAfterOwnClose: true,
        dropsAfterPeerClose: true,
      ),
    ),
  );

  runTransportConnectionConformanceTests(
    name: 'the reference that loses the messages of an early close',
    earlyCloseLosesMessages: true,
    connect: () async =>
        connectPair(() => ReferenceConnection(losesEarlyMessages: true)),
  );
}
