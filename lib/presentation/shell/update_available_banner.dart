import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/mango_colors.dart';
import '../../core/update/web_version_checker.dart';
import '../settings/widgets/app_updater.dart';

/// Banner superior de versión nueva.
///
/// Web: aparece cuando el checker detectó un `version.json` distinto al del
/// arranque; «Actualizar ahora» recarga el navegador.
///
/// Windows y Android: aparece cuando la versión nueva firmada ya se bajó sola
/// (app_updater.dart); «Instalar» la instala cuando la cajera lo toca. La
/// descarga no muestra nada: sin snackbars ni barras mientras se trabaja.
class UpdateAvailableBanner extends ConsumerWidget {
  const UpdateAvailableBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(webUpdateAvailableProvider)) {
      return _Bar(
        text: 'Hay una versión nueva disponible. Actualiza para obtener las '
            'últimas mejoras.',
        action: 'Actualizar ahora',
        icon: Icons.refresh_rounded,
        onPressed: () =>
            ref.read(webUpdateAvailableProvider.notifier).reloadApp(),
      );
    }

    final update = ref.watch(appUpdaterProvider);
    final installing = update.phase == AppUpdatePhase.installing;
    if (!update.isReady && !installing) return const SizedBox.shrink();
    final version = update.release?.version ?? '';
    final detail = update.needsPermission
        ? 'Permite «Instalar apps desconocidas» para MangoPOS y toca Instalar '
              'otra vez.'
        : update.message;
    return _Bar(
      text: installing
          ? 'Instalando la versión $version…'
          : 'La versión $version está lista para instalar.',
      detail: detail,
      action: 'Instalar',
      icon: Icons.system_update_alt_rounded,
      onPressed: installing
          ? null
          : () => confirmAndInstallAppUpdate(context, ref),
    );
  }
}

class _Bar extends StatelessWidget {
  final String text;
  final String? detail;
  final String action;
  final IconData icon;
  final VoidCallback? onPressed;

  const _Bar({
    required this.text,
    required this.action,
    required this.icon,
    required this.onPressed,
    this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: MangoColors.primaryOrange.withValues(alpha: 0.12),
      child: Container(
        width: double.infinity,
        decoration: const BoxDecoration(
          border: Border(
            bottom: BorderSide(color: Color(0x33F97316)),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(
              Icons.system_update_alt_rounded,
              color: MangoColors.primaryOrange,
              size: 20,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    text,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: Color(0xFF7C2D12),
                    ),
                  ),
                  if (detail != null && detail!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        detail!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF7C2D12),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: onPressed,
              style: FilledButton.styleFrom(
                backgroundColor: MangoColors.primaryOrange,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
              ),
              icon: Icon(icon, size: 18),
              label: Text(action),
            ),
          ],
        ),
      ),
    );
  }
}
