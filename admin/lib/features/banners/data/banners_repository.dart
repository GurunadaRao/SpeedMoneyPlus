import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/network/api_client.dart';
import '../domain/banner_models.dart';

/// Home banners over `/api/admin/banners`. Small on purpose: list, save, delete, upload a picture.
abstract interface class BannersRepository {
  Future<List<HomeBanner>> list();
  Future<HomeBanner> create(BannerDraft draft);
  Future<HomeBanner> update(String bannerId, BannerDraft draft);
  Future<void> delete(String bannerId);
  Future<HomeBanner> uploadImage(String bannerId, List<int> bytes, {required String contentType});

  /// Absolute URL for a server-relative picture path.
  String imageUrl(String path);
}

class BannersApiRepository implements BannersRepository {
  BannersApiRepository(this._api);

  final ApiClient _api;

  HomeBanner _one(Map<String, dynamic> j) => HomeBanner.fromJson(j);

  @override
  Future<List<HomeBanner>> list() async {
    final res = await _api.get('/api/admin/banners');
    return (res['banners'] as List? ?? const []).map((b) => _one((b as Map).cast<String, dynamic>())).toList();
  }

  @override
  Future<HomeBanner> create(BannerDraft draft) async => _one(await _api.post('/api/admin/banners', body: draft.toJson()));

  @override
  Future<HomeBanner> update(String bannerId, BannerDraft draft) async =>
      _one(await _api.put('/api/admin/banners/$bannerId', body: draft.toJson()));

  @override
  Future<void> delete(String bannerId) => _api.delete('/api/admin/banners/$bannerId');

  @override
  Future<HomeBanner> uploadImage(String bannerId, List<int> bytes, {required String contentType}) async =>
      _one(await _api.putBytes('/api/admin/banners/$bannerId/image', bytes, contentType: contentType));

  @override
  String imageUrl(String path) => '${AppConfig.backendOrigin}$path';
}

/// The only place the concrete repository is chosen; override in tests with a fake.
final bannersRepositoryProvider = Provider<BannersRepository>((ref) => BannersApiRepository(ref.watch(apiClientProvider)));

final bannersProvider = FutureProvider.autoDispose<List<HomeBanner>>(
  (ref) => ref.watch(bannersRepositoryProvider).list(),
  retry: (_, _) => null,
);
