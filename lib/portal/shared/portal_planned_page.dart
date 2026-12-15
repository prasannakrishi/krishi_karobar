import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../../utils/constants/colors.dart';

/// Honest placeholder for a section whose screen is not built yet. It never
/// shows sample data.
class PortalPlannedPage extends StatelessWidget {
  const PortalPlannedPage({super.key, required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.construction_outlined, color: UColors.primary),
              const SizedBox(height: 12),
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(AppLocalizations.of(context).statePlanned, textAlign: TextAlign.center),
            ],
          ),
        ),
      ),
    );
  }
}
