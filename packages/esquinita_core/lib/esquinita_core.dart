/// Pure Dart domain shared by the app and the server. No Flutter, no drift.
library;

export 'src/money/money.dart';
export 'src/printing/code_page.dart';
export 'src/printing/escpos_encoder.dart';
export 'src/printing/mono_bitmap.dart';
export 'src/printing/print_document.dart';
export 'src/scanning/scan_filter.dart';
export 'src/auth/password_hash.dart';
export 'src/auth/permissions.dart';
export 'src/business/ruc.dart';
export 'src/catalog/barcode_check.dart';
export 'src/catalog/catalog_edit.dart';
export 'src/catalog/create_product.dart';
export 'src/catalog/internal_barcode.dart';
export 'src/catalog/presentation.dart';
export 'src/inventory/adjust_stock.dart';
export 'src/inventory/close_inventory_count.dart';
export 'src/inventory/stock.dart';
export 'src/sales/weight.dart';
export 'src/sync/sync_command.dart';
export 'src/sync/uuid_v7.dart';
