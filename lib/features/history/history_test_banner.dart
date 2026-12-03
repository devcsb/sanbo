import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../home/session_controller.dart';

/// The native factory and Google demo IDs exist only in the Android debug APK.
class HistoryTestBanner extends ConsumerStatefulWidget {
  const HistoryTestBanner({super.key});

  static bool get supported => kDebugMode && !kIsWeb && Platform.isAndroid;

  @override
  ConsumerState<HistoryTestBanner> createState() => _HistoryTestBannerState();
}

class _HistoryTestBannerState extends ConsumerState<HistoryTestBanner> {
  late final AppLifecycleListener _lifecycle;
  bool _foreground =
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final resumed = state == AppLifecycleState.resumed;
        if (resumed != _foreground) setState(() => _foreground = resumed);
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final idle = ref.watch(
      sessionControllerProvider.select(
        (state) =>
            state.session == null &&
            !state.isTracking &&
            !state.isBusy &&
            !state.needsRecovery &&
            !state.canRetryRecovery,
      ),
    );
    if (!idle ||
        !_foreground ||
        !TickerMode.valuesOf(context).enabled ||
        ModalRoute.isCurrentOf(context) != true) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth.floor();
        return _BannerView(key: ValueKey(width), width: width);
      },
    );
  }
}

class _BannerView extends StatefulWidget {
  const _BannerView({required super.key, required this.width});
  final int width;

  @override
  State<_BannerView> createState() => _BannerViewState();
}

class _BannerViewState extends State<_BannerView> {
  static const viewType = 'sanbo/history_test_banner';
  bool _failed = false;

  Future<void> _load(int viewId) async {
    if (!mounted) return;
    var loaded = false;
    try {
      loaded =
          await MethodChannel('$viewType/$viewId')
              .invokeMethod<bool>('load')
              .timeout(const Duration(minutes: 1), onTimeout: () => false) ==
          true;
    } on PlatformException {
      // Loading the ad is optional; history remains available offline.
    } on MissingPluginException {
      // A platform view can be disposed while the request is in flight.
    }
    if (mounted && !loaded) setState(() => _failed = true);
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: SizedBox(
        height: 64,
        child: AndroidView(
          viewType: viewType,
          creationParams: widget.width,
          creationParamsCodec: const StandardMessageCodec(),
          onPlatformViewCreated: _load,
        ),
      ),
    );
  }
}
