import 'package:flutter/widgets.dart';

import '../../l10n/app_localizations.dart';

/// One entry in a portal sidebar. Pure data, so it can be unit tested.
///
/// [builder] is null for sections whose screen does not exist yet; those are
/// shown as "Planned" placeholders rather than rebuilt or faked.
class PortalDestination {
  const PortalDestination({
    required this.id,
    required this.icon,
    required this.label,
    this.builder,
    this.isAllowed,
  });

  /// Stable id used for route guards and tests ("dashboard", "audit-logs").
  final String id;
  final IconData icon;
  final String Function(AppLocalizations l10n) label;
  final WidgetBuilder? builder;

  /// Extra guard evaluated at render time. Null means "always allowed once the
  /// portal itself is authorized". A hidden entry is never the only protection:
  /// the destination's own screen/server must still enforce access.
  final bool Function()? isAllowed;

  bool get isPlanned => builder == null;
  bool get allowed => isAllowed?.call() ?? true;
}

/// Returns the destinations a person may see, preserving order.
List<PortalDestination> visibleDestinations(
  Iterable<PortalDestination> all,
) => all.where((d) => d.allowed).toList(growable: false);

/// Resolves a requested destination id to a visible one. An unknown or hidden
/// id falls back to the first visible destination (never to a hidden page).
String resolveDestinationId(
  Iterable<PortalDestination> visible,
  String? requestedId,
) {
  final list = visible.toList(growable: false);
  if (list.isEmpty) return '';
  for (final d in list) {
    if (d.id == requestedId) return d.id;
  }
  return list.first.id;
}
