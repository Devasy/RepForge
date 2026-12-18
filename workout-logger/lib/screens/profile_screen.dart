// profile_screen.dart — User preferences, data management, and about

import 'dart:async' show unawaited;
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:intl/intl.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../services/workout_provider.dart';
import '../services/settings_provider.dart';
import '../services/exercise_guide_cache.dart';
import '../services/managers/pr_manager.dart';
import '../services/managers/conversation_manager.dart';
import '../services/ai/gemini_ai_service.dart';
import '../services/interfaces/health_connect_service_interface.dart';
import '../services/managers/readiness_manager.dart';
import '../services/health_data_sync_service.dart';
import '../services/mcp/mcp_activity.dart';
import '../theme/app_theme.dart';
import 'mcp/mcp_beta_screen.dart';
import 'widgets/profile_sections.dart';
import 'widgets/health_workout_import_card.dart';
import 'widgets/langfuse_settings.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key, this.guideCache});

  final ExerciseGuideCache? guideCache;

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen>
    with WidgetsBindingObserver {
  bool _isExporting = false;
  bool _isDownloadingGuides = false;
  int _guidesDownloaded = 0;

  Future<void> _downloadAllGuides() async {
    setState(() {
      _isDownloadingGuides = true;
      _guidesDownloaded = 0;
    });
    try {
      await (widget.guideCache ?? ExerciseGuideCache.instance).downloadAll(
        onProgress: (done, _) {
          if (mounted) setState(() => _guidesDownloaded = done);
        },
      );
      if (mounted) {
        _showSnack(
          'All exercise photo guides are available offline.',
          AppColors.success,
        );
      }
    } catch (_) {
      if (mounted) {
        _showSnack(
          'Download stopped. $_guidesDownloaded guides saved; tap to retry.',
          AppColors.error,
        );
      }
    } finally {
      if (mounted) setState(() => _isDownloadingGuides = false);
    }
  }

  bool _isImporting = false;
  bool _isRequestingHcPermission = false;
  bool _isRequestingReadinessPermission = false;
  bool _isSyncingHealthData = false;
  String _appVersion = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    PackageInfo.fromPlatform().then((info) {
      if (mounted) setState(() => _appVersion = info.version);
    });
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _reconcileHealthConnectState(),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _reconcileHealthConnectState();
    }
  }

  Future<void> _reconcileHealthConnectState() async {
    if (!mounted) return;
    final settings = context.read<SettingsProvider>();
    if (!settings.healthConnectEnabled && !settings.readinessEnabled) return;
    try {
      final hc = context.read<IHealthConnectService>();
      final available = await hc.isAvailable();
      if (!available) {
        if (mounted) await settings.setHealthConnectEnabled(false);
        if (mounted) await settings.setReadinessEnabled(false);
        return;
      }
      if (settings.healthConnectEnabled) {
        final hasPerms = await hc.hasPermissions();
        if (!hasPerms && mounted) {
          await settings.setHealthConnectEnabled(false);
        }
      }
      if (settings.readinessEnabled) {
        final granted = await hc.grantedReadTypes();
        if (granted.isEmpty && mounted) {
          await settings.setReadinessEnabled(false);
        }
      }
    } catch (e) {
      debugPrint('HC reconciliation error: $e');
      if (mounted) await settings.setHealthConnectEnabled(false);
      if (mounted) await settings.setReadinessEnabled(false);
    }
  }

  Future<void> _requestHealthConnectPermission() async {
    setState(() => _isRequestingHcPermission = true);
    try {
      final hc = context.read<IHealthConnectService>();
      final available = await hc.isAvailable();
      if (!available) {
        if (mounted) {
          _showSnack(
            'Health Connect is not available on this device.',
            AppColors.error,
          );
        }
        return;
      }

      bool granted = await hc.hasPermissions();
      if (!granted) {
        try {
          granted = await hc.requestPermissions();
        } catch (_) {
          granted = await hc.hasPermissions();
        }
      }

      if (!mounted) return;
      if (granted) {
        final settings = context.read<SettingsProvider>();
        await settings.setHealthConnectEnabled(true);
        _showSnack('Health Connect connected!', AppColors.success);
      } else {
        _showSnack(
          'Open Health Connect → App permissions → RepForge and enable Exercise.',
          AppColors.warning,
        );
      }
    } catch (e) {
      if (mounted) {
        _showSnack('Could not connect to Health Connect.', AppColors.error);
      }
    } finally {
      if (mounted) setState(() => _isRequestingHcPermission = false);
    }
  }

  Future<void> _requestReadinessPermission() async {
    debugPrint('[Readiness] toggle tapped — starting permission flow');
    setState(() => _isRequestingReadinessPermission = true);
    try {
      final hc = context.read<IHealthConnectService>();
      final available = await hc.isAvailable();
      debugPrint('[Readiness] isAvailable = $available');
      if (!available) {
        if (mounted) {
          _showSnack(
            'Health Connect is not available on this device.',
            AppColors.error,
          );
        }
        return;
      }

      // Any single granted read type is enough — readiness components
      // degrade independently when data is missing.
      var granted = await hc.grantedReadTypes();
      debugPrint('[Readiness] granted before request = $granted');
      if (granted.isEmpty) {
        debugPrint('[Readiness] requesting read permissions…');
        try {
          await hc.requestReadPermissions();
        } catch (e) {
          debugPrint('[Readiness] requestReadPermissions threw: $e');
        }
        granted = await hc.grantedReadTypes();
        debugPrint('[Readiness] granted after request = $granted');
      }

      if (!mounted) return;
      if (granted.isNotEmpty) {
        debugPrint('[Readiness] permissions granted — enabling readiness');
        final settings = context.read<SettingsProvider>();
        await settings.setReadinessEnabled(true);
        if (!mounted) return;
        // Compute the first snapshot right away so the home card appears.
        unawaited(context.read<ReadinessManager>().refresh(force: true));
        _showSnack('Readiness insights enabled!', AppColors.success);
      } else {
        debugPrint(
          '[Readiness] still no granted types — showing manual instructions',
        );
        _showSnack(
          'Open Health Connect → App permissions → RepForge and allow Sleep and Heart rate.',
          AppColors.warning,
        );
      }
    } catch (e) {
      debugPrint('[Readiness] unexpected error: $e');
      if (mounted) {
        _showSnack('Could not connect to Health Connect.', AppColors.error);
      }
    } finally {
      if (mounted) setState(() => _isRequestingReadinessPermission = false);
    }
  }

  Future<void> _syncHealthDataNow() async {
    setState(() => _isSyncingHealthData = true);
    try {
      final sync = context.read<HealthDataSyncService?>();
      if (sync == null) {
        if (mounted) {
          _showSnack('Health data sync is not available.', AppColors.error);
        }
        return;
      }
      await sync.sync(force: true);
      if (mounted) _showSnack('Coach data synced!', AppColors.success);
    } catch (e) {
      if (mounted) _showSnack('Sync failed. Try again later.', AppColors.error);
    } finally {
      if (mounted) setState(() => _isSyncingHealthData = false);
    }
  }

  Future<void> _exportToFile() async {
    if (_isExporting) return;
    setState(() => _isExporting = true);
    final watch = Stopwatch()..start();
    var stage = 'collect';
    debugPrint('[Backup] export started');
    try {
      final provider = context.read<WorkoutProvider>();
      final jsonString = await provider.exportAllData();
      stage = 'temporaryDirectory';
      final tempDir = await getTemporaryDirectory();
      final dateStr = DateFormat('yyyy-MM-dd_HHmmss').format(DateTime.now());
      final file = File('${tempDir.path}/repforge_backup_$dateStr.json');
      stage = 'writeFile';
      await file.writeAsString(jsonString, flush: true);
      debugPrint(
        '[Backup] file written: bytes=${await file.length()} elapsedMs=${watch.elapsedMilliseconds}',
      );
      stage = 'share';
      // ignore: deprecated_member_use
      final result = await Share.shareXFiles([
        XFile(file.path),
      ], subject: 'RepForge Backup');
      debugPrint(
        '[Backup] share finished: status=${result.status.name} elapsedMs=${watch.elapsedMilliseconds}',
      );
      if (!mounted) return;
      if (result.status == ShareResultStatus.success) {
        _showSnack('Backup exported successfully!', AppColors.success);
      }
    } catch (e, stack) {
      debugPrint(
        '[Backup] export failed: stage=$stage elapsedMs=${watch.elapsedMilliseconds} type=${e.runtimeType}',
      );
      debugPrintStack(stackTrace: stack);
      if (mounted) {
        _showSnack('Export failed. Please try again.', AppColors.error);
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _importFromFile() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardHigh,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        title: Text(
          'Import Backup',
          style: TextStyle(
            fontFamily: 'Geist',
            color: AppColors.textPrimary,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'This will merge the backup with your existing data. '
          'Select a .json RepForge backup file to continue.',
          style: TextStyle(fontFamily: 'Geist', color: AppColors.textSoft),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: TextStyle(fontFamily: 'Geist', color: AppColors.textMuted),
            ),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: TextButton.styleFrom(foregroundColor: AppColors.primary),
            child: Text(
              'Choose File',
              style: TextStyle(
                fontFamily: 'Geist',
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    setState(() => _isImporting = true);
    try {
      final pickedFile = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['json'],
      );
      if (pickedFile?.path == null) {
        if (mounted) setState(() => _isImporting = false);
        return;
      }
      final file = File(pickedFile!.path!);
      final jsonString = await file.readAsString();
      final data = jsonDecode(jsonString);
      if (!mounted) return;
      final provider = context.read<WorkoutProvider>();
      final settings = context.read<SettingsProvider>();
      final prManager = context.read<PRManager?>();
      final conversations = context.read<ConversationManager?>();
      final gemini = context.read<GeminiAiService?>();
      await provider.importData(jsonString, refresh: false);
      try {
        await provider.refreshAfterImport();
        await settings.init();
        gemini?.init(
          settings.activeAiApiKey,
          backend: settings.geminiBackend,
          model: settings.geminiModel,
          maxToolRounds: settings.geminiMaxToolRounds,
          thinkingLevel: settings.geminiThinkingLevel,
          allowModelFallbacks: settings.allowModelFallbacks,
          webSearchEnabled: settings.webSearchEnabled,
        );
        await prManager?.load();
        await conversations?.loadConversations();
      } catch (error, stack) {
        debugPrint('Post-import refresh failed: $error\n$stack');
        if (mounted) {
          _showSnack(
            'Backup merged, but some data did not refresh. Restart the app.',
            AppColors.warning,
          );
        }
        return;
      }
      if (!mounted) return;
      int count(String key) =>
          data is Map && data[key] is List ? (data[key] as List).length : 0;
      final sessionCount = count('sessions');
      final routineCount = count('routines');
      final chatCount = count('conversations');
      final programCount = count('trainingPrograms');
      _showSnack(
        'Backup merged: $sessionCount sessions, $routineCount routines, $chatCount chats, $programCount programs in file. Existing IDs kept.',
        AppColors.success,
      );
    } catch (e) {
      if (mounted) {
        _showSnack('Import failed. Invalid backup file.', AppColors.error);
      }
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  void _showSnack(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(fontFamily: 'Geist', color: AppColors.textPrimary),
        ),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsProvider>();
    final mcp = context.watch<McpBetaController?>();

    return Scaffold(
      backgroundColor: AppColors.background,
      body: CustomScrollView(
        physics: const BouncingScrollPhysics(),
        slivers: [
          _buildHero(),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              0,
              AppSpacing.md,
              AppSpacing.md,
            ),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                PreferencesSection(
                  settings: settings,
                  onHaptic: () => HapticFeedback.selectionClick(),
                ),
                const SizedBox(height: AppSpacing.md),
                HealthConnectSection(
                  settings: settings,
                  isLoading: _isRequestingHcPermission,
                  onToggle: (value) async {
                    if (value) {
                      await _requestHealthConnectPermission();
                    } else {
                      await settings.setHealthConnectEnabled(false);
                    }
                  },
                  isReadinessLoading: _isRequestingReadinessPermission,
                  onReadinessToggle: (value) async {
                    if (value) {
                      await _requestReadinessPermission();
                    } else {
                      await settings.setReadinessEnabled(false);
                    }
                  },
                  isHealthSyncLoading: _isSyncingHealthData,
                  onHealthSyncNow: _isSyncingHealthData
                      ? null
                      : _syncHealthDataNow,
                ),
                const SizedBox(height: AppSpacing.md),
                const HealthWorkoutImportCard(),
                const SizedBox(height: AppSpacing.md),
                DataManagementSection(
                  isExporting: _isExporting,
                  isImporting: _isImporting,
                  onExport: _isExporting ? null : _exportToFile,
                  onImport: _isImporting ? null : _importFromFile,
                ),
                const SizedBox(height: AppSpacing.md),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.download_for_offline_outlined),
                    title: const Text('Download all exercise guides'),
                    subtitle: Text(
                      _isDownloadingGuides
                          ? 'Downloading guide ${_guidesDownloaded + 1} of 6…'
                          : 'Save 12 curated photos for offline viewing',
                    ),
                    trailing: _isDownloadingGuides
                        ? const CircularProgressIndicator()
                        : const Icon(Icons.chevron_right),
                    onTap: _isDownloadingGuides ? null : _downloadAllGuides,
                  ),
                ),
                const SizedBox(height: AppSpacing.md),
                const AiSettingsSection(),
                if (mcp != null) ...[
                  const SizedBox(height: AppSpacing.md),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.link),
                      title: const Text('Desktop AI access (beta)'),
                      subtitle: Text(
                        mcp.pendingApprovals.isNotEmpty
                            ? 'A desktop change is ready for review'
                            : mcp.isActive
                            ? 'Pairing is active'
                            : 'Pair with an MCP client',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const McpBetaScreen(),
                        ),
                      ),
                    ),
                  ),
                ],
                if (kDebugMode) ...[
                  const SizedBox(height: AppSpacing.md),
                  const DeveloperFeaturesSection(),
                ],
                const SizedBox(height: AppSpacing.md),
                AboutSection(appVersion: _appVersion),
                const SizedBox(height: AppSpacing.xxl),
              ]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHero() {
    return SliverToBoxAdapter(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Ambient violet wash centred at top
          Positioned(
            top: -80,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                width: 400,
                height: 400,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      AppColors.primary.withValues(alpha: 0.28),
                      Colors.transparent,
                    ],
                    stops: const [0, 0.65],
                  ),
                ),
              ),
            ),
          ),
          SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.lg,
                AppSpacing.xl,
                AppSpacing.lg,
                AppSpacing.lg,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Brand avatar
                      Container(
                        width: 60,
                        height: 60,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(AppRadius.lg),
                          gradient: const LinearGradient(
                            colors: [AppColors.primary, Color(0xFF5B21B6)],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: AppColors.primaryGlow(0.50),
                              blurRadius: 24,
                              spreadRadius: -4,
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.fitness_center_rounded,
                          color: Colors.white,
                          size: 28,
                        ),
                      ),
                      const Spacer(),
                      // Version pill
                      if (_appVersion.isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.glass3,
                            borderRadius: BorderRadius.circular(AppRadius.full),
                            border: Border.all(
                              color: AppColors.glassBorderStrong,
                            ),
                          ),
                          child: Text(
                            'v$_appVersion',
                            style: TextStyle(
                              fontFamily: 'GeistMono',
                              color: AppColors.textMuted,
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Text(
                    'RepForge',
                    style: TextStyle(
                      fontFamily: 'Geist',
                      color: AppColors.textPrimary,
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.6,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Settings & preferences',
                    style: TextStyle(
                      fontFamily: 'Geist',
                      color: AppColors.textMuted,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
