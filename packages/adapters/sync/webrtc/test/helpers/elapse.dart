// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

/// Lets [duration] of fake time pass.
Future<void> elapse(Duration duration) => Future<void>.delayed(duration);

/// Runs what is ready and what it starts, when no long timer is needed: 20
/// turns of the fake zone of `inFakeTime`.
Future<void> settle() => elapse(const Duration(milliseconds: 20));
