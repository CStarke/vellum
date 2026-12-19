import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitResponse, PlatformDispatcher;

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'core/db/vellum_database.dart';
import 'core/utils/debug_log.dart';
import 'features/group_listen/sync_protocol.dart';
import 'features/player/cover_uri_signer.dart';
import 'features/player/vellum_audio_handler.dart';
import 'state/vellum_providers.dart';
import 'ui/screens/library_screen.dart';
import 'ui/theme/vellum_theme.dart';
import 'ui/widgets/group_listen_sheet.dart';

/// Records anything nobody caught (including failed fire-and-forget futures) in
/// the debug log, then lets Flutter report it as usual.
void _logUncaughtErrors() {
  final defaultOnError = FlutterError.onError;
  FlutterError.onError = (details) {
    vlog(
      'flutter',
      'Error ${details.context?.toDescription() ?? 'in framework'}',
      details.exceptionAsString(),
    );
    defaultOnError?.call(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    final origin = stack.toString().trim().split('\n').take(4).join('\n    ');
    vlog('uncaught', 'Unhandled error', '$error\n    $origin');
    return false;
  };
}

/// Runs one shutdown step, so a failure can't stop the app from closing.
Future<void> _exitStep(String name, Future<void> Function() step) async {
  try {
    await step();
  } catch (e) {
    vlog('app', 'Shutdown step "$name" failed', e);
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _logUncaughtErrors();

  final db = await VellumDatabase.open();
  final coverCacheDir = await resolveCoverCacheDir();
  if (!kIsWeb && Platform.isAndroid) {
    // Must run before any cover URI is published (notification, Android Auto).
    await CoverUriSigner.init((await getApplicationSupportDirectory()).path);
  }
  final initialSettings = await db.getSettings();
  final audioHandler = await VellumAudioHandler.create(
    db,
    onEnsureReadPermission: (path) =>
        ensureAndroidStorageReadPermission(probePath: path),
  );

  runApp(
    ProviderScope(
      overrides: [
        vellumDatabaseProvider.overrideWithValue(db),
        coverCacheDirProvider.overrideWithValue(coverCacheDir),
        audioHandlerProvider.overrideWithValue(audioHandler),
        initialSettingsProvider.overrideWithValue(initialSettings),
      ],
      child: const VellumApp(),
    ),
  );
}

class VellumApp extends ConsumerStatefulWidget {
  const VellumApp({super.key});

  @override
  ConsumerState<VellumApp> createState() => _VellumAppState();
}

class _VellumAppState extends ConsumerState<VellumApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  late final AppLifecycleListener _lifecycleListener;
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    final audioHandler = ref.read(audioHandlerProvider);
    final db = ref.read(vellumDatabaseProvider);
    _lifecycleListener = AppLifecycleListener(
      onResume: () =>
          unawaited(ref.read(groupListenControllerProvider).onAppResumed()),
      onPause: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onHide: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onDetach: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onExitRequested: () async {
        final party = ref.read(groupListenControllerProvider);
        if (party.state.isInRoom) {
          await _exitStep(
            'leave party',
            () => party
                .leaveRoom(awaitClose: true)
                .timeout(const Duration(seconds: 2), onTimeout: () {}),
          );
        }
        await _exitStep('stop playback', audioHandler.disposeHandler);
        await _exitStep('close database', db.close);
        return AppExitResponse.exit;
      },
    );
    _initDeepLinks();
  }

  void _initDeepLinks() {
    if (kIsWeb ||
        !(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      return;
    }
    try {
      final appLinks = AppLinks();
      appLinks.getInitialLink().then((uri) {
        if (uri != null) _handleIncomingUri(uri);
      }).catchError((Object e) {
        vlog('app', 'Reading the launch link failed', e);
      });
      _linkSub = appLinks.uriLinkStream.listen(
        _handleIncomingUri,
        onError: (Object e) => vlog('app', 'Invite link stream failed', e),
      );
    } catch (e) {
      vlog('app', 'Invite links are unavailable', e);
    }
  }

  void _handleIncomingUri(Uri uri) {
    if (parseRoomInvite(uri.toString()) == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final navCtx = _navigatorKey.currentContext;
      if (!mounted || navCtx == null || !navCtx.mounted) return;
      showGroupListenSheet(navCtx, initialInvite: uri.toString());
    });
  }

  @override
  void dispose() {
    _linkSub?.cancel();
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accentPreset = ref.watch(
      settingsProvider.select((s) => s.value?.accentPreset ?? 'amber'),
    );

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Vellum',
      debugShowCheckedModeBanner: false,
      theme: buildVellumTheme(accentPreset),
      home: const LibraryScreen(),
    );
  }
}
