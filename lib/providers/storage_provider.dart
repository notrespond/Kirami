import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/storage/account_cache_store.dart';
import '../core/storage/account_vault_store.dart';
import '../core/storage/storage_service.dart';

final storageServiceProvider = Provider<StorageService>(
  (ref) => StorageService(),
);

final accountCacheStoreProvider = Provider<AccountCacheStore>(
  (ref) => AccountCacheStore(),
);

final accountVaultStoreProvider = Provider<AccountVaultStore>(
  (ref) => AccountVaultStore(),
);
