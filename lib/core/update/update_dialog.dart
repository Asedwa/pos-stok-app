import 'package:material_ui/material_ui.dart';
import 'package:pos_stok_app/core/update/app_update_service.dart';

/// Modal dialog presenting an available GitHub Release update with release
/// notes and live download-and-install progress.
class UpdateDialog extends StatefulWidget {
  const UpdateDialog({
    super.key,
    required this.currentVersion,
    required this.release,
    required this.devicePlatform,
    required this.updateService,
  });

  final String currentVersion;
  final ReleaseInfo release;
  final String devicePlatform;
  final AppUpdateService updateService;

  @override
  State<UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<UpdateDialog> {
  bool _isDownloading = false;
  double _progress = 0;
  String? _errorMessage;

  Future<void> _startDownloadAndInstall() async {
    if (_isDownloading) return;
    setState(() {
      _isDownloading = true;
      _progress = 0;
      _errorMessage = null;
    });
    try {
      await widget.updateService.downloadAndInstall(
        release: widget.release,
        devicePlatform: widget.devicePlatform,
        onProgress: (value) {
          if (!mounted) return;
          setState(() {
            _progress = value;
          });
        },
      );
      if (mounted) {
        Navigator.of(context).pop(true);
      }
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _errorMessage = error.toString();
      });
    } finally {
      if (mounted) {
        setState(() {
          _isDownloading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final hasInstaller = widget.release.hasDirectInstaller;

    return AlertDialog(
      icon: Icon(Icons.system_update_outlined, color: colors.primary, size: 32),
      title: const Text('Yeni Güncelleme Mevcut'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Sürüm: v${widget.currentVersion} → v${widget.release.version}',
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (widget.release.releaseNotes.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Yenilikler:',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 4),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    widget.release.releaseNotes,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              if (!hasInstaller) ...[
                const SizedBox(height: 12),
                Text(
                  'Bu sürümde cihazınız (${widget.devicePlatform}) için doğrudan kurulum dosyası eklenmemiş. GitHub sayfasından indirebilirsiniz:\n${widget.release.htmlUrl}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
              if (_isDownloading) ...[
                const SizedBox(height: 16),
                LinearProgressIndicator(value: _progress > 0 ? _progress : null),
                const SizedBox(height: 6),
                Text(
                  'İndiriliyor... %${(_progress * 100).round()}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Text(
                  _errorMessage!,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.error,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _isDownloading ? null : () => Navigator.of(context).pop(),
          child: const Text('Daha Sonra'),
        ),
        if (hasInstaller)
          FilledButton.icon(
            onPressed: _isDownloading ? null : _startDownloadAndInstall,
            icon: const Icon(Icons.download_outlined),
            label: const Text('İndir ve Güncelle'),
          ),
      ],
    );
  }
}
