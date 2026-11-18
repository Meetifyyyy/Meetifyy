import 'bootstrap/bootstrap.dart';

/// Build with `--flavor <dev|playtest|prod> --dart-define-from-file=config/<flavour>.json`
/// (mobile/README.md); the config is read in `core/config/app_config.dart`.
Future<void> main() => bootstrap();
