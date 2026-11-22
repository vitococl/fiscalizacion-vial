import 'package:flutter/material.dart';

import 'data/repositories/hazards_repository.dart';
import 'data/services/partner_feed_service.dart';
import 'data/services/settings_service.dart';
import 'data/services/waze_feed_service.dart';
import 'ui/features/map/view_models/hazards_view_model.dart';
import 'ui/features/map/views/map_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final settingsService = SettingsService();
  final wazeService = WazeFeedService();
  final partnerService = PartnerFeedService();
  final repository = HazardsRepository(
    wazeService: wazeService,
    partnerService: partnerService,
  );
  final viewModel = HazardsViewModel(
    repository: repository,
    settingsService: settingsService,
  )..initialize();

  runApp(FiscalizacionWazeApp(viewModel: viewModel));
}

class FiscalizacionWazeApp extends StatelessWidget {
  const FiscalizacionWazeApp({super.key, required this.viewModel});

  final HazardsViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Fiscalización Vial Waze',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF0277BD),
          brightness: Brightness.light,
        ),
      ),
      home: MapScreen(viewModel: viewModel),
    );
  }
}
