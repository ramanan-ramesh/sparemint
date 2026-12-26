import 'dart:async';

import 'package:equatable/equatable.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../app/app_services.dart';

class LoadState<T> extends Equatable {
  const LoadState({this.data, this.error});

  final T? data;
  final String? error;

  bool get isLoading => data == null && error == null;

  @override
  List<Object?> get props => [data, error];
}

/// A cubit whose state is a read model loaded from the services. It
/// reloads whenever a transaction commits, so every screen follows the
/// store without being told what changed.
///
/// Reloads are coalesced: while one is running, any number of further
/// changes lead to exactly one more reload afterwards. An import that
/// commits once per message therefore costs a handful of reloads, not one
/// per message.
abstract class StoreCubit<T> extends Cubit<LoadState<T>> {
  StoreCubit(this.services) : super(LoadState<T>()) {
    _subscription = services.store.changes.listen((_) => unawaited(refresh()));
    unawaited(Future<void>.microtask(refresh));
  }

  final AppServices services;
  late final StreamSubscription<Set<String>> _subscription;
  bool _loading = false;
  bool _stale = false;

  Future<T> load();

  Future<void> refresh() async {
    if (isClosed) return;
    if (_loading) {
      _stale = true;
      return;
    }
    _loading = true;
    try {
      do {
        _stale = false;
        try {
          final data = await load();
          if (isClosed) return;
          emit(LoadState(data: data));
        } on Object catch (error) {
          if (isClosed) return;
          emit(LoadState(data: state.data, error: error.toString()));
        }
      } while (_stale);
    } finally {
      _loading = false;
    }
  }

  @override
  Future<void> close() async {
    await _subscription.cancel();
    return super.close();
  }
}

/// Renders the data of a [StoreCubit], or a progress or error placeholder.
class LoadView<C extends StoreCubit<T>, T> extends StatelessWidget {
  const LoadView({super.key, required this.builder});

  final Widget Function(BuildContext context, T data) builder;

  @override
  Widget build(BuildContext context) => BlocBuilder<C, LoadState<T>>(
    builder: (context, state) {
      final data = state.data;
      if (data != null) return builder(context, data);
      if (state.error != null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Something went wrong.\n${state.error}',
              textAlign: TextAlign.center,
            ),
          ),
        );
      }
      return ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: const Center(child: CircularProgressIndicator()),
      );
    },
  );
}
