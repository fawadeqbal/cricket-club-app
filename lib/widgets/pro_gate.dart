import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../data/app_state.dart';
import '../screens/more/pro_screen.dart';

/// Returns true when the club has Pro (or an active trial). Otherwise shows
/// the paywall and returns whether the club upgraded.
Future<bool> requirePro(BuildContext context) async {
  final s = context.read<AppState>();
  if (s.isPro) return true;
  await Navigator.push(
      context, MaterialPageRoute(builder: (_) => const ProScreen()));
  return s.isPro;
}
