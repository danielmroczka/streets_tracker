import 'package:flutter/material.dart';

import '../../app_config.dart' show appBuildNumber;
import '../../data/release_notes.dart';
import '../../gpx_downloader_stub.dart' if (dart.library.js_interop) '../../gpx_downloader_web.dart';
import '../../main.dart' show appVersion;
import '../../services/auth_service.dart';

class AdminReleasesTab extends StatelessWidget {
  const AdminReleasesTab({
    super.key,
    required this.apiBaseUrl,
    required this.apkAvailable,
    required this.apkBuilding,
    required this.apkBuiltAt,
    required this.remoteAppVersion,
    required this.apkBuildError,
    required this.onBuildApk,
    required this.onCheckUpdates,
  });

  final String apiBaseUrl;
  final bool apkAvailable;
  final bool apkBuilding;
  final String? apkBuiltAt;
  final String? remoteAppVersion;
  final String? apkBuildError;
  final VoidCallback onBuildApk;
  final VoidCallback onCheckUpdates;

  @override
  Widget build(BuildContext context) {
    final builtAt = apkBuiltAt;
    final err = apkBuildError;
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: appReleaseNotes.length + 1,
      itemBuilder: (context, index) {
        if (index == 0) {
          return Card(
            margin: const EdgeInsets.only(bottom: 12),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Mobile Install & Updates',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'PWA: Open in mobile browser and tap "Install app / Add to Home Screen". Updates apply automatically via reload.\n'
                    'Android APK ($appVersion${remoteAppVersion != null && remoteAppVersion != appVersion ? ', server: $remoteAppVersion' : ''}): Build and publish to ./data/releases/streets-tracker-latest.apk:',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const SelectableText(
                      './scripts/build_android_apk.sh $appVersion $appBuildNumber http://<SERVER_IP>:8080/api/v1',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 12),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: apkAvailable
                            ? () => downloadGpxUrl('$apiBaseUrl/app/android/latest.apk')
                            : null,
                        icon: const Icon(Icons.android, size: 18),
                        label: Text(
                          apkAvailable
                              ? 'Download Android APK${builtAt != null && builtAt.length >= 16 ? ' (built ${builtAt.substring(0, 16).replaceFirst('T', ' ')})' : ' (v${remoteAppVersion ?? appVersion})'}'
                              : 'APK not uploaded on server',
                        ),
                      ),
                      ValueListenableBuilder<AuthUser?>(
                        valueListenable: AuthState.currentUser,
                        builder: (_, user, _) {
                          if (user == null || (!user.isAdmin && user.id != 1)) {
                            return const SizedBox.shrink();
                          }
                          return FilledButton.icon(
                            onPressed: apkBuilding ? null : onBuildApk,
                            icon: apkBuilding
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.build, size: 18),
                            label: Text(apkBuilding ? 'Building APK...' : 'Build Android APK'),
                          );
                        },
                      ),
                      OutlinedButton.icon(
                        onPressed: onCheckUpdates,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: const Text('Check for updates'),
                      ),
                    ],
                  ),
                  if (err != null) ...[
                    const SizedBox(height: 8),
                    Text(err, style: const TextStyle(color: Colors.red, fontSize: 12)),
                  ],
                ],
              ),
            ),
          );
        }
        final note = appReleaseNotes[index - 1];
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Chip(
                      label: Text(
                        note.version,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        note.title,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
                      ),
                    ),
                    Text(
                      note.date,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                for (final item in note.changes)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $item', style: const TextStyle(fontSize: 13)),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
