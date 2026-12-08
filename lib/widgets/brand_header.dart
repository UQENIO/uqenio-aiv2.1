import 'package:flutter/material.dart';
import '../core/app_theme.dart';

class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key, this.subtitle});
  final String? subtitle;

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Container(
            width: 76,
            height: 76,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(colors: [AppColors.cyan, AppColors.violet]),
            ),
            child: const Icon(Icons.all_inclusive_rounded, size: 48, color: Colors.white),
          ),
          const SizedBox(height: 18),
          const Text('UQENIO AI', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: 2)),
          if (subtitle != null) ...[
            const SizedBox(height: 7),
            Text(subtitle!, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.textMuted)),
          ],
        ],
      );
}

class ErrorPanel extends StatelessWidget {
  const ErrorPanel({super.key, required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;
  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.danger.withValues(alpha: .10), borderRadius: BorderRadius.circular(14), border: Border.all(color: AppColors.danger.withValues(alpha: .3))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.error_outline, color: AppColors.danger),
          const SizedBox(width: 10),
          Expanded(child: Text(message, style: const TextStyle(color: Colors.white))),
          if (onRetry != null) IconButton(onPressed: onRetry, icon: const Icon(Icons.refresh)),
        ]),
      );
}
