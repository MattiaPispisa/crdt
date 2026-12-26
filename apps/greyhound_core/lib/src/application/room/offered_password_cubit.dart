// Copyright 2025 Mattia Pispisa
// SPDX-License-Identifier: MIT

import 'package:flutter_bloc/flutter_bloc.dart';

import 'package:greyhound_core/src/services/room/room_access.dart';

/// Carries a password from where it is given, an invite or the home page, to
/// the room it opens, without passing through the address.
///
/// The state is the last offer nobody took, or `null`. It stays in memory:
/// never persist it.
class OfferedPasswordCubit extends Cubit<RoomInvite?> {
  /// Starts without an offer.
  OfferedPasswordCubit() : super(null);

  /// Offers [password] for [roomId], in place of the offer before it.
  void offer(String roomId, String password) =>
      emit(RoomInvite(roomId: roomId, password: password));

  /// Removes and returns the password offered for [roomId], if any.
  String? take(String roomId) {
    final offer = state;
    if (offer == null || offer.roomId != roomId) {
      return null;
    }
    emit(null);
    return offer.password;
  }
}
