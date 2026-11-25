import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:fs_shim/fs.dart' as fs_shim;
import 'package:fs_shim/fs_io.dart' as fs;
import 'package:fs_shim/fs_memory.dart' as fs;
import 'package:fs_shim/fs_shim.dart' as fs;
import 'package:fs_shim/utils/path.dart';
import 'package:path/path.dart' as p;
import 'package:tekartik_common_utils/date_time_utils.dart';
import 'package:tekartik_common_utils/map_utils.dart';
import 'package:tekartik_firebase/firebase_mixin.dart';
import 'package:tekartik_firebase_local/firebase_local.dart';
import 'package:tekartik_firebase_storage/storage.dart';
import 'package:tekartik_firebase_storage/utils/content_type.dart';
import 'package:tekartik_firebase_storage/utils/link.dart';

import 'import.dart';

class StorageServiceFs
    with FirebaseProductServiceMixin<FirebaseStorage>
    implements StorageService {
  final fs.FileSystem fileSystem;
  final String? basePath;

  StorageServiceFs(this.fileSystem, {this.basePath});

  @override
  Storage storage(App app) {
    return getInstance(app, () {
      if (app is! AppLocal) {
        throw StateError('App must be of type AppLocal');
      }
      var storage = StorageFs(this, app);
      return storage;
    });
  }
}

StorageServiceFs? _storageServiceMemory;

StorageServiceFs get storageServiceFsMemory =>
    _storageServiceMemory ??= StorageServiceFs(fs.newFileSystemMemory());

StorageServiceFs newStorageServiceFsMemory() =>
    StorageServiceFs(fs.newFileSystemMemory());

StorageServiceFs? _storageServiceIo;

StorageServiceFs get storageServiceFsIo =>
    _storageServiceIo ??= StorageServiceFs(fs.fileSystemIo);

class FileFs with FileMixin implements File {
  @override
  final BucketFs bucket;
  final String path;
  String get filename => fsFile.fs.path.basename(path);
  String get dataPath => bucket.getFsFileDataPath(path);

  String get metaPath => bucket.getFsFileMetaPath(path);

  fs_shim.File get fsFile => bucket.fs.file(dataPath);

  fs_shim.File get fsMetaFile => bucket.fs.file(metaPath);

  FileFs({required this.bucket, required this.path, this.metadata});

  @override
  final FileMetadataFs? metadata;

  Future<FileMetadataFs> _writeFileMeta(
    Uint8List? bytes,
    StorageUploadFileOptions? options,
  ) async {
    Future<FileMetadataFs> doWriteMeta() async {
      var md5Hash = md5.convert(bytes!).toString();
      var size = bytes.length;
      var dateUpdated = DateTime.now().toUtc();
      var contentType =
          options?.contentType ??
          firebaseStorageContentTypeFromFilename(filename) ??
          firebaseStorageDefaultContentType;
      var metadata = FileMetadataFs(
        md5Hash: md5Hash,
        dateUpdated: dateUpdated,
        size: size,
        contentType: contentType,
        cacheControl: options?.cacheControl,
        contentDisposition: options?.contentDisposition,
        metadata: options?.metadata,
      );
      // Write meta
      // print('fsMetaFile: $fsMetaFile');
      await fsMetaFile.writeAsString(jsonEncode(metadata.toMap()));
      return metadata;
    }

    try {
      return await doWriteMeta();
    } catch (_) {
      try {
        await fsMetaFile.parent.create(recursive: true);
      } catch (_) {}
      // try again
      return await doWriteMeta();
    }
  }

  @override
  Future<void> writeAsBytes(Uint8List? bytes) async {
    return await upload(bytes);
  }

  @override
  Future<void> upload(
    Uint8List? bytes, {
    StorageUploadFileOptions? options,
  }) async {
    Future doWriteData() async {
      // Write data
      await fsFile.writeAsBytes(bytes!);
    }

    try {
      await doWriteData();
    } catch (_) {
      try {
        await fsFile.parent.create(recursive: true);
      } catch (_) {}
      try {
        await fsMetaFile.parent.create(recursive: true);
      } catch (_) {}
      // try again
      await doWriteData();
    }

    await _writeFileMeta(bytes, options);
  }

  @override
  Future<Uint8List> download() => readAsBytes();

  @override
  Future<Uint8List> readAsBytes() async {
    return await fsFile.readAsBytes();
  }

  @override
  Future<bool> exists() async {
    return fsFile.exists();
  }

  @override
  Future delete() async {
    // The data first: it fails for a missing file, the metadata may be
    // missing (generated on demand by getOrGenerateMeta).
    await fsFile.delete();
    try {
      await fsMetaFile.delete();
    } on fs_shim.FileSystemException catch (_) {}
  }

  @override
  String get name => path;

  @override
  String toString() => 'FileFs($name)';

  @override
  Future<FileMetadata> getMetadata() => bucket.getOrGenerateMeta(name);
}

class BucketFs with BucketMixin implements Bucket {
  final StorageFs storage;
  @override
  final String name;

  String get dataPath => fs.path.join(localPath, 'data');

  String get metaPath => fs.path.join(localPath, 'meta');
  late String localPath;

  BucketFs(this.storage, String? name) : name = name ?? '_default' {
    if (storage.service.basePath != null) {
      localPath = fs.path.join(storage.service.basePath!, this.name);
    } else {
      localPath = fs.path.join(
        toContextPath(fs.path, storage.app.localPath),
        'storage',
        this.name,
      );
    }
  }

  @override
  FileFs file(String path) => FileFs(bucket: this, path: path);

  Future<bool> _exists() async {
    return await storage.service.fileSystem.directory(localPath).exists();
  }

  @override
  Future<bool> exists() async {
    if (!await _exists()) {
      // Always create the default bucket
      if (name == storage.app.options.storageBucket) {
        await create();
      } else {
        return false;
      }
    }
    return true;
  }

  @override
  Future<void> create() async {
    await storage.service.fileSystem
        .directory(localPath)
        .create(recursive: true);
  }

  fs_shim.FileSystem get fs => storage.service.fileSystem;

  String _fixFsName(String name) {
    if (name.startsWith('/')) {
      name = name.substring(1);
    }
    if (name.isEmpty) {
      return name;
    }
    return toContextPath(fs.path, name);
  }

  /// The data path of [name], the whole bucket data for a null or empty name
  /// (a `getFiles` prefix).
  String getFsFileDataPath(String? name) {
    var fsName = name == null ? '' : _fixFsName(name);
    return fsName.isEmpty ? dataPath : fs.path.join(dataPath, fsName);
  }

  String getFsFileMetaPath(String? name) => name == null
      ? metaPath
      : fs.path.join(metaPath, '${_fixFsName(name)}.json');

  Future<FileMetadataFs> getOrGenerateMeta(String name) async {
    // TODO handle directories
    try {
      return FileMetadataFs.fromMap(
        jsonDecode(await fs.file(getFsFileMetaPath(name)).readAsString())
            as Map,
      );
    } catch (e) {
      // ignore: avoid_print
      print('Generating missing meta for $name');
      var file = this.file(name);
      var bytes = await file.readAsBytes();
      return await file._writeFileMeta(bytes, null);
    }
  }

  @override
  Future<GetFilesResponse> getFiles([GetFilesOptions? options]) async {
    var bucketDataPath = dataPath;
    // A plain string prefix, like Cloud Storage: 'dir' matches 'dir/a',
    // 'dir2/b' and 'dirx'. The deepest folder it names is listed, then
    // filtered on the whole prefix.
    var prefix = options?.prefix ?? '';
    if (prefix.startsWith('/')) {
      prefix = prefix.substring(1);
    }
    var lastSlashIndex = prefix.lastIndexOf('/');
    var parentDataPath = getFsFileDataPath(
      lastSlashIndex < 0 ? null : prefix.substring(0, lastSlashIndex),
    );
    List<fs_shim.FileSystemEntity> files;
    try {
      files = await fs.directory(parentDataPath).list(recursive: true).toList();
    } on fs_shim.FileSystemException catch (_) {
      // Not found?
      files = <fs_shim.FileSystemEntity>[];
    }
    // devPrint(files);

    // Handle windows case to convert to url.
    String toStoragePath(String path) =>
        toPosixPath(fs.path.relative(path, from: bucketDataPath));

    var names = <String>[];
    for (var file in files) {
      if (await fs.isFile(file.path)) {
        var name = toStoragePath(file.path);
        if (name.startsWith(prefix)) {
          names.add(name);
        }
      }
    }
    // Sorted by storage name, which the page token is compared to.
    names.sort();

    // The page token is the name of the first file of the page.
    var pageToken = options?.pageToken;
    if (pageToken != null) {
      var startIndex = names.indexWhere(
        (name) => name.compareTo(pageToken) >= 0,
      );
      names = startIndex < 0 ? <String>[] : names.sublist(startIndex);
    }

    // limit?
    var maxResults = options?.maxResults ?? 1000;
    String? nextMarker;
    if (names.length > maxResults) {
      // set next marker
      nextMarker = names[maxResults];

      names = names.sublist(0, maxResults);
    }

    // Convert
    var storageFiles = <File>[];
    for (var name in names) {
      var metadata = await getOrGenerateMeta(name);
      storageFiles.add(FileFs(bucket: this, path: name, metadata: metadata));
    }

    return GetFilesResponseFs(
      storageFiles,
      nextMarker == null
          ? null
          : (options ?? GetFilesOptions()).copyWith(pageToken: nextMarker),
    );
  }
}

class StorageFs
    with FirebaseAppProductMixin<FirebaseStorage>, StorageMixin
    implements Storage {
  @override
  final StorageServiceFs service;
  @override
  final AppLocal app;

  StorageFs(this.service, this.app);

  @override
  BucketFs bucket([String? name]) {
    return BucketFs(this, name);
  }

  @override
  ReferenceFs ref([String? path]) {
    return ReferenceFs(this, path);
  }
}

class ReferenceFs with ReferenceMixin {
  final StorageFs storage;
  final String? path;

  ReferenceFs(this.storage, this.path);

  @override
  Future<String> getDownloadUrl() async {
    var refLink = StorageFileRef.fromLink(Uri.parse(path!));
    var context = storage.service.fileSystem.path;
    var dataPath = context.absolute(storage.bucket(refLink.bucket).dataPath);
    var filePath = context.join(dataPath, toContextPath(context, refLink.path));
    // Encoded: a '#', a '?' or a '%' in a name stays in the path.
    return Uri.file(
      filePath,
      windows: context.style == p.Style.windows,
    ).toString();
  }
}

class GetFilesResponseFs implements GetFilesResponse {
  @override
  final List<File> files;

  @override
  final GetFilesOptions? nextQuery;

  GetFilesResponseFs(this.files, this.nextQuery);

  @override
  String toString() => {
    'files': files,
    if (nextQuery != null) 'nextQuery': nextQuery,
  }.toString();
}

class FileMetadataFs implements FileMetadata {
  @override
  final String md5Hash;

  @override
  final DateTime dateUpdated;

  @override
  final int size;

  /// Mime type
  @override
  final String? contentType;

  /// Cache-Control value
  @override
  final String? cacheControl;

  /// Content-Disposition value the file was uploaded with
  /// (`StorageUploadFileOptions.contentDisposition`), null when none.
  final String? contentDisposition;

  /// Custom metadata the file was uploaded with
  /// (`StorageUploadFileOptions.metadata`), null when none.
  final Map<String, String>? metadata;

  Map<String, Object?> toMap() => {
    'md5Hash': md5Hash,
    'dateUpdated': dateUpdated.toUtc().toIso8601String(),
    'size': size,
    if (contentType != null) 'contentType': contentType,
    if (cacheControl != null) 'cacheControl': cacheControl,
    if (contentDisposition != null) 'contentDisposition': contentDisposition,
    if (metadata != null) 'metadata': metadata,
  };

  FileMetadataFs({
    required this.md5Hash,
    required this.dateUpdated,
    required this.size,
    required this.contentType,
    this.cacheControl,
    this.contentDisposition,
    this.metadata,
  });

  factory FileMetadataFs.fromMap(Map map) {
    var md5Hash = mapStringValue(map, 'md5Hash')!;
    var dateUpdated = anyToDateTime(mapStringValue(map, 'dateUpdated'))!;
    var size = mapIntValue(map, 'size')!;
    var contentType = mapStringValue(map, 'contentType');
    var cacheControl = mapStringValue(map, 'cacheControl');
    var metadata = map['metadata'];
    return FileMetadataFs(
      md5Hash: md5Hash,
      dateUpdated: dateUpdated,
      size: size,
      contentType: contentType,
      cacheControl: cacheControl,
      contentDisposition: mapStringValue(map, 'contentDisposition'),
      metadata: metadata is Map
          ? {
              for (var entry in metadata.entries)
                '${entry.key}': '${entry.value}',
            }
          : null,
    );
  }
}
