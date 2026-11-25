/// The shared storage tests: [runStorageTests] (on its own app),
/// [runStorageAppTests] (on your app) and [TestStorageOptions].
library;

import 'package:dev_test/test.dart';
import 'package:path/path.dart';
import 'package:tekartik_common_utils/common_utils_import.dart';
import 'package:tekartik_firebase_storage/storage.dart';
import 'package:tekartik_firebase_storage_test/src/import.dart';

export 'package:tekartik_firebase_storage/storage.dart';

/// Where the suite works: [bucket] (default: the app storage bucket),
/// [rootPath] (prefix of every file path) and [skipDefaultBucketExists] (do
/// not check that the bucket exists).
class TestStorageOptions {
  final String? bucket;
  final String? rootPath;

  var skipDefaultBucketExists = false;
  TestStorageOptions({
    this.bucket,
    this.rootPath,
    this.skipDefaultBucketExists = false,
  });

  @override
  String toString() => {
    'bucket': bucket,
    'rootPath': rootPath,
    if (skipDefaultBucketExists)
      'skipDefaultBucketExists': skipDefaultBucketExists,
  }.toString();
}

extension TestStorageOptionsExt on TestStorageOptions {
  TestStorageOptions copyWith({
    bool? skipDefaultBucketExists,
    String? rootPath,
  }) {
    return TestStorageOptions(
      bucket: bucket,
      rootPath: rootPath ?? this.rootPath,
      skipDefaultBucketExists:
          skipDefaultBucketExists ?? this.skipDefaultBucketExists,
    );
  }

  TestStorageOptions withAddedPath(String path) {
    if (rootPath == null) {
      return copyWith(rootPath: path);
    } else {
      return copyWith(rootPath: url.join(rootPath!, path));
    }
  }
}

@Deprecated('Use runStorageTests')
void run({
  required Firebase firebase,
  required StorageService storageService,
  AppOptions? options,
  required TestStorageOptions storageOptions,
}) => runStorageTests(
  firebase: firebase,
  storageService: storageService,
  options: options,
  storageOptions: storageOptions,
);

/// Declares the storage tests on a new app of [firebase] (with [options]),
/// deleted in `tearDownAll`.
void runStorageTests({
  required Firebase firebase,
  required StorageService storageService,
  AppOptions? options,
  required TestStorageOptions storageOptions,
}) {
  var app = firebase.initializeApp(options: options);

  tearDownAll(() {
    return app.delete();
  });

  runStorageAppTests(
    app,
    storageService: storageService,
    storageOptions: storageOptions,
  );
}

@Deprecated('Use runStorageAppTests')
void runApp(
  App app, {
  required StorageService storageService,
  required TestStorageOptions storageOptions,
}) => runStorageAppTests(
  app,
  storageService: storageService,
  storageOptions: storageOptions,
);

/// Declares the storage tests on [app] (not deleted).
void runStorageAppTests(
  App app, {
  required StorageService storageService,
  required TestStorageOptions storageOptions,
}) {
  String filePath(String path) {
    if (storageOptions.rootPath != null) {
      return url.join(storageOptions.rootPath!, path);
    }
    return path;
  }

  var storageBucket =
      storageOptions.bucket ?? appOptionsGetStorageBucket(app.options);
  var storage = storageService.storage(app);
  test('app', () {
    expect(storage.app, app);
    expect(storage.service, storageService);
    expect(storageService.storage(app), storage);
    expect(app.getProduct<FirebaseStorage>(), storage);
  });
  group('storage', () {
    late Bucket bucket;
    setUp(() {
      // Add any setup code here
      bucket = storage.bucket(storageBucket);
    });
    test('storage', () {
      expect(storage, isNotNull);
    });

    group('bucket', () {
      test('default_bucket', () {
        var bucket = storage.bucket();
        expect(bucket, isNotNull);
        expect(bucket.name, isNotNull);
      }, skip: 'Default bucket can be null');

      test('bucket', () {
        try {
          var bucket = storage.bucket('test');
          expect(bucket.name, 'test');
        } catch (e) {
          // An implementation might not support it, test failures still fail.
          expect(e, isNot(isA<TestFailure>()));
        }
      });
      test('exists', () async {
        if (!storageOptions.skipDefaultBucketExists) {
          expect(await bucket.exists(), isTrue);
        }
        expect(
          await storage.bucket('dummy-azeiourieozuoe-dev.appspot.com').exists(),
          isFalse,
        );
      });
    });

    group('file', () {
      // print('#: ${storageBucket.runtimeType}');
      var bucket = storage.bucket(storageBucket);

      test('exists', () async {
        var file = bucket.file(filePath('dummy-file-that-should-not-exists'));

        expect(await file.exists(), isFalse);
      });
      test('save_download_delete', () async {
        var file = bucket.file(filePath('file.to_delete.txt'));
        await file.exists();
        await file.writeAsString('simple content');
        expect(await file.exists(), isTrue);
        expect(await file.readAsString(), 'simple content');
        await file.delete();
        expect(await file.exists(), isFalse);
      });
      test('save_bytes', () async {
        var file = bucket.file(filePath('file.save_bytes.bin'));
        // A List<int> that is not a Uint8List.
        // ignore: deprecated_member_use
        await file.save(<int>[1, 2, 3]);
        expect(await file.readAsBytes(), [1, 2, 3]);
        await file.delete();
      });
    });

    group('test bucket', () {
      String getFullPath(String path) => filePath(path);

      test('write_read_file', () async {
        var file = bucket.file(getFullPath('simple_file.txt'));
        try {
          await file.delete();
        } catch (_) {}

        final now = DateTime.now().toUtc();
        var content = now.toIso8601String();
        await file.writeAsString(content);
        expect(await file.exists(), isTrue);
        // Last text
        var readContent = await file.readAsString();
        var readDateTime = DateTime.tryParse(readContent)!;
        // expect(String.fromCharCodes(await file.download()), content);
        // There is a one hour cache
        expect(now.difference(readDateTime), lessThan(Duration(minutes: 65)));

        readContent = utf8.decode(await file.readAsBytes());
        readDateTime = DateTime.tryParse(readContent)!;
        // expect(String.fromCharCodes(await file.download()), content);
        // There is a one hour cache
        expect(now.difference(readDateTime), lessThan(Duration(minutes: 65)));
      });

      test('list_files', () async {
        var now = DateTime.now();
        var content = 'storage_list_files_test';
        await bucket
            .file(filePath('test/list_files/no/file0.txt'))
            .writeAsString(content);
        await bucket
            .file(filePath('test/list_files/yes/file1.txt'))
            .writeAsString(content);
        await bucket
            .file(filePath('test/list_files/yes/sub/file2.txt'))
            .writeAsString(content);
        await bucket
            .file(filePath('test/list_files/yes/other_sub/sub/file3.txt'))
            .writeAsString(content);

        var files = <File>[];
        var listFilePath = filePath('test/list_files/yes');

        var query = GetFilesOptions(
          maxResults: 2,
          prefix: listFilePath,
          autoPaginate: false,
        );
        var response = await bucket.getFiles(query);
        files.addAll(response.files);

        String? lastFirstPath;
        var pageCount = 1;
        while (response.nextQuery != null) {
          // Bounded: a backend always giving a next query fails here.
          expect(++pageCount, lessThan(10));
          response = await bucket.getFiles(response.nextQuery);
          var firstPath = response.files.firstOrNull?.name;
          if (firstPath != null) {
            expect(firstPath, isNot(lastFirstPath));
          }
          lastFirstPath = firstPath;
          files.addAll(response.files);
        }
        var names = files.map((e) => e.name).toList()..sort();
        // Assume the directory was empty before
        expect(names, [
          filePath('test/list_files/yes/file1.txt'),
          filePath('test/list_files/yes/other_sub/sub/file3.txt'),
          filePath('test/list_files/yes/sub/file2.txt'),
        ]);
        // Check meta
        var file = files.firstWhere(
          (element) =>
              element.name == filePath('test/list_files/yes/file1.txt'),
        );
        // This happens on flutter.
        if (file.metadata != null) {
          expect(file.metadata!.dateUpdated.isBefore(now), isFalse);
          expect(
            file.metadata!.md5Hash,
            isNotEmpty,
          ); // 'abd848eb171be7fa03d8e29223fcbe78');
          expect(file.metadata!.size, 23);
        }
      });

      test('list_files_pages', () async {
        var names = [
          for (var i = 1; i <= 5; i++) filePath('test/list_files_pages/f$i'),
        ];
        for (var name in names) {
          await bucket.file(name).writeAsString('page');
        }
        var listed = <String>[];
        var pageCount = 0;
        GetFilesOptions? query = GetFilesOptions(
          maxResults: 2,
          prefix: filePath('test/list_files_pages/'),
          autoPaginate: false,
        );
        while (query != null) {
          var response = await bucket.getFiles(query);
          // maxResults is the page size: 5 files need 3 pages at least.
          expect(response.files.length, lessThanOrEqualTo(2));
          listed.addAll(response.files.map((file) => file.name));
          query = response.nextQuery;
          // Bounded: a backend always giving a next query fails here.
          expect(++pageCount, lessThan(10));
        }
        expect(pageCount, greaterThanOrEqualTo(3));
        // Every file once, whatever the pages.
        expect(listed..sort(), names);
      }, timeout: const Timeout(Duration(minutes: 2)));

      test('list_files_meta', () async {
        var content = 'storage_list_files_test';
        await bucket
            .file(filePath('test/meta/file0.txt'))
            .writeAsString(content);

        var query = GetFilesOptions(
          maxResults: 2,
          prefix: filePath('test/meta/'),
          autoPaginate: false,
        );
        var response = await bucket.getFiles(query);
        var file1 = response.files.first;

        response = await bucket.getFiles(query);
        var file2 = response.files.first;
        // This happens on flutter.
        if (file1.metadata != null) {
          expect(file1.metadata!.size, file2.metadata!.size);
          expect(file1.metadata!.dateUpdated, file2.metadata!.dateUpdated);
          expect(file1.metadata!.md5Hash, file2.metadata!.md5Hash);
        }
      });

      test('file_get_meta', () async {
        var content = 'storage_get_meta_test';
        var file = bucket.file(filePath('test/get_meta/file0.txt'));
        if (await file.exists()) {
          await file.delete();
        }
        expect(await file.exists(), isFalse);

        try {
          await file.getMetadata();
          fail('should fail');
        } catch (e) {
          expect(e, isNot(const TypeMatcher<TestFailure>()));
        }

        await file.writeAsString(content);

        var metadata = await file.getMetadata();
        expect(metadata.size, greaterThanOrEqualTo(content.length));
        expect(metadata.dateUpdated, isNotNull);
        expect(metadata.md5Hash, isNotNull);
      });

      test('file_with_meta', () async {
        var content = 'storage_with_meta_test';
        var file = bucket.file(filePath('test/with_meta/file0.txt'));
        if (await file.exists()) {
          await file.delete();
        }
        expect(await file.exists(), isFalse);

        try {
          await file.getMetadata();
          fail('should fail');
        } catch (e) {
          expect(e, isNot(const TypeMatcher<TestFailure>()));
        }

        // Not the type guessed from the .txt name.
        await file.upload(
          utf8.encode(content),
          options: StorageUploadFileOptions(contentType: 'application/json'),
        );

        var metadata = await file.getMetadata();
        expect(metadata.size, greaterThanOrEqualTo(content.length));
        expect(metadata.dateUpdated, isNotNull);
        expect(metadata.md5Hash, isNotNull);
        expect(metadata.contentType, 'application/json');
        expect(metadata.cacheControl, isNull);
      });
      test('file_with_cache_control', () async {
        var content = 'storage_with_cache_control_test';
        var cacheControl = 'public, max-age=31536000, immutable';
        var file = bucket.file(filePath('test/with_cache_control/file0.txt'));
        await file.upload(
          utf8.encode(content),
          options: StorageUploadFileOptions(
            contentType: 'application/json',
            cacheControl: cacheControl,
          ),
        );

        var metadata = await file.getMetadata();
        expect(metadata.size, content.length);
        expect(metadata.contentType, 'application/json');
        expect(metadata.cacheControl, cacheControl);
        expect(await file.readAsString(), content);

        // Listed files carry it too (no listed metadata on flutter).
        var response = await bucket.getFiles(
          GetFilesOptions(
            prefix: filePath('test/with_cache_control/'),
            autoPaginate: false,
          ),
        );
        var listedMetadata = response.files.first.metadata;
        if (listedMetadata != null) {
          expect(listedMetadata.contentType, 'application/json');
          expect(listedMetadata.cacheControl, cacheControl);
        }

        // Overwritten without it, the file loses it.
        await file.upload(utf8.encode(content));
        metadata = await file.getMetadata();
        expect(metadata.cacheControl, isNull);
      });
      test('file_with_content_disposition_and_metadata', () async {
        // Taken by every implementation (kept where the backend can, the
        // file metadata does not read them back): the file is there, as
        // it was sent.
        var content = 'storage_with_content_disposition_test';
        var file = bucket.file(
          filePath('test/with_content_disposition/file0.txt'),
        );
        await file.upload(
          utf8.encode(content),
          options: StorageUploadFileOptions(
            contentType: 'text/plain',
            contentDisposition: 'attachment; filename="file0.txt"',
            metadata: {'kind': 'test'},
          ),
        );
        var metadata = await file.getMetadata();
        expect(metadata.size, content.length);
        expect(metadata.contentType, 'text/plain');
        expect(await file.readAsString(), content);
      });
      test('file_with_detected_meta', () async {
        var content = 'storage_with_meta_detected_test';
        var file = bucket.file(filePath('test/with_detected_meta/file0.txt'));
        if (await file.exists()) {
          await file.delete();
        }
        expect(await file.exists(), isFalse);

        try {
          await file.getMetadata();
          fail('should fail');
        } catch (e) {
          expect(e, isNot(const TypeMatcher<TestFailure>()));
        }

        await file.upload(utf8.encode(content));

        var metadata = await file.getMetadata();
        expect(metadata.size, greaterThanOrEqualTo(content.length));
        expect(metadata.dateUpdated, isNotNull);
        expect(metadata.md5Hash, isNotNull);
        expect(metadata.contentType, 'text/plain');
      });

      test('file_no_type', () async {
        var content = 'storage_no_meta_detected_test';
        var file = bucket.file(filePath('test/no_detected_meta/file0.bin'));
        if (await file.exists()) {
          await file.delete();
        }
        expect(await file.exists(), isFalse);

        try {
          await file.getMetadata();
          fail('should fail');
        } catch (e) {
          expect(e, isNot(const TypeMatcher<TestFailure>()));
        }

        await file.upload(utf8.encode(content));

        var metadata = await file.getMetadata();
        expect(metadata.size, greaterThanOrEqualTo(content.length));
        expect(metadata.dateUpdated, isNotNull);
        expect(metadata.md5Hash, isNotNull);
        expect(metadata.contentType, 'application/octet-stream');
      });
      test('list_no_files', () async {
        var query = GetFilesOptions(
          maxResults: 2,
          prefix: filePath('test/dummy_path_that_should_not_exists'),
          autoPaginate: false,
        );
        var response = await bucket.getFiles(query);
        // devPrint(response);
        expect(response.files, isEmpty);
      });
    });
  });
}
