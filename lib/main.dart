import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/db/vellum_database.dart';
import 'features/player/vellum_audio_handler.dart';
import 'state/vellum_providers.dart';
import 'ui/screens/library_screen.dart';
import 'ui/theme/vellum_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final db = await VellumDatabase.open();
  final coverCacheDir = await resolveCoverCacheDir();
  final audioHandler = await VellumAudioHandler.create(db);

  runApp(
    ProviderScope(
      overrides: [
        vellumDatabaseProvider.overrideWithValue(db),
        coverCacheDirProvider.overrideWithValue(coverCacheDir),
        audioHandlerProvider.overrideWithValue(audioHandler),
      ],
      child: VellumApp(audioHandler: audioHandler),
    ),
  );
}

class VellumApp extends ConsumerStatefulWidget {
  const VellumApp({super.key, required this.audioHandler});

  final VellumAudioHandler audioHandler;

  @override
  ConsumerState<VellumApp> createState() => _VellumAppState();
}

class _VellumAppState extends ConsumerState<VellumApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onPause: () => widget.audioHandler.persistCurrentSpot(force: true),
      onHide: () => widget.audioHandler.persistCurrentSpot(force: true),
      onDetach: () => widget.audioHandler.persistCurrentSpot(force: true),
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).value;
    final accentPreset = settings?.accentPreset ?? 'amber';

    return MaterialApp(
      title: 'Vellum',
      debugShowCheckedModeBanner: false,
      theme: buildVellumTheme(accentPreset),
      home: const LibraryScreen(),
    );
  }
}
