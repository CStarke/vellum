import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'core/db/vellum_database.dart';
import 'features/player/vellum_audio_handler.dart';
import 'state/vellum_providers.dart';
import 'ui/screens/library_screen.dart';
import 'ui/theme/vellum_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = await VellumDatabase.open();
  final coverCacheDir = await resolveCoverCacheDir();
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
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    final audioHandler = ref.read(audioHandlerProvider);
    final db = ref.read(vellumDatabaseProvider);
    _lifecycleListener = AppLifecycleListener(
      onPause: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onHide: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onDetach: () => unawaited(audioHandler.persistCurrentSpot(force: true)),
      onExitRequested: () async {
        await audioHandler.disposeHandler();
        await db.close();
        return AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accentPreset = ref.watch(
      settingsProvider.select((s) => s.value?.accentPreset ?? 'amber'),
    );

    return MaterialApp(
      title: 'Vellum',
      debugShowCheckedModeBanner: false,
      theme: buildVellumTheme(accentPreset),
      home: const LibraryScreen(),
    );
  }
}
