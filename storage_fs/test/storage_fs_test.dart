library;

import 'dart:typed_data';

import 'package:fs_shim/fs_memory.dart';
import 'package:path/path.dart';
import 'package:tekartik_firebase_local/firebase_local.dart';
import 'package:tekartik_firebase_storage/utils/link.dart';
import 'package:tekartik_firebase_storage_fs/src/storage_fs.dart';
import 'package:tekartik_firebase_storage_fs/storage_fs.dart';
import 'package:test/test.dart';

void main() {
  group('storage_fs', () {
    test('new', () async {
      var app = newFirebaseAppLocal();
      var fs = newFileSystemMemory();
      var storageService = newStorageServiceFs(
        fileSystem: fs,
        basePath: 'base',
      );
      var storage = storageService.storage(app);
      var file = storage.bucket().file('test');
      await file.writeAsString('text');
      var fsFile = fs.file('/base/_default/data/test');
      expect(await fsFile.readAsString(), 'text');

      file = storage.bucket().file('/test');
      await file.writeAsString('text2');
      fsFile = fs.file('/base/_default/data/test');
      expect(await fsFile.readAsString(), 'text2');
    });
    test('bucket localPath with basePath', () {
      var app = newFirebaseAppLocal();
      var fs = newFileSystemMemory();
      var storageService = newStorageServiceFs(
        fileSystem: fs,
        basePath: 'base',
      );
      var storage = storageService.storage(app);
      var bucket = storage.bucket() as BucketFs;
      expect(bucket.localPath, 'base/_default');
      var file = bucket.file('test');
      expect(file.fsFile.path, 'base/_default/data/test');
      file = bucket.file('/test');
      expect(file.fsFile.path, 'base/_default/data/test');

      app.delete();
    });
    test('bucket localPath without basePath', () {
      var app = newFirebaseAppLocal();
      var fs = newFileSystemMemory();
      var storageService = newStorageServiceFs(fileSystem: fs);
      var storage = storageService.storage(app);
      var bucket = storage.bucket() as BucketFs;
      expect(
        bucket.localPath,
        '.dart_tool/tekartik_firebase_local/local/storage/_default',
      );
      var file = bucket.file('test');
      expect(file.fsFile.path, url.join(bucket.localPath, 'data/test'));
      file = bucket.file('/test');
      expect(file.fsFile.path, url.join(bucket.localPath, 'data/test'));

      app.delete();
    });
    test('file bucket and metadata', () async {
      var app = newFirebaseAppLocal();
      var storageService = newStorageServiceFs(
        fileSystem: newFileSystemMemory(),
      );
      var bucket = storageService.storage(app).bucket();
      var file = bucket.file('a.txt');
      // Only a listed file has metadata.
      expect(file.metadata, isNull);
      expect(file.bucket, bucket);
      await app.delete();
    });
    test('upload options: content disposition and custom metadata', () async {
      var app = newFirebaseAppLocal();
      var storageService = newStorageServiceFs(
        fileSystem: newFileSystemMemory(),
      );
      var bucket = storageService.storage(app).bucket();
      var bytes = Uint8List.fromList([1, 2, 3]);
      // None given: none kept.
      await bucket.file('plain.bin').upload(bytes);
      var plain =
          await bucket.file('plain.bin').getMetadata() as FileMetadataFs;
      expect(plain.contentDisposition, isNull);
      expect(plain.metadata, isNull);
      expect(plain.toMap().keys, isNot(contains('metadata')));

      await bucket
          .file('report.pdf')
          .upload(
            bytes,
            options: StorageUploadFileOptions(
              contentType: 'application/pdf',
              contentDisposition: 'attachment; filename="report.pdf"',
              metadata: {'firebaseStorageDownloadTokens': 'abc', 'kind': 'x'},
            ),
          );
      // Kept with the file, read again from its stored meta.
      var metadata =
          await bucket.file('report.pdf').getMetadata() as FileMetadataFs;
      expect(metadata.contentType, 'application/pdf');
      expect(metadata.contentDisposition, 'attachment; filename="report.pdf"');
      expect(metadata.metadata, {
        'firebaseStorageDownloadTokens': 'abc',
        'kind': 'x',
      });
      expect(FileMetadataFs.fromMap(metadata.toMap()).metadata, {
        'firebaseStorageDownloadTokens': 'abc',
        'kind': 'x',
      });
      expect(await bucket.file('report.pdf').readAsBytes(), bytes);
      // Uploaded again without them: gone.
      await bucket.file('report.pdf').upload(bytes);
      metadata =
          await bucket.file('report.pdf').getMetadata() as FileMetadataFs;
      expect(metadata.contentDisposition, isNull);
      expect(metadata.metadata, isNull);
      await app.delete();
    });
    test('delete without metadata', () async {
      var app = newFirebaseAppLocal();
      var fs = newFileSystemMemory();
      var storageService = newStorageServiceFs(fileSystem: fs, basePath: 'b');
      var file = storageService.storage(app).bucket().file('nometa.bin');
      // Data written outside the storage, no metadata file.
      var fsFile = fs.file('/b/_default/data/nometa.bin');
      await fsFile.parent.create(recursive: true);
      await fsFile.writeAsBytes(Uint8List.fromList([1, 2]));
      expect(await file.exists(), isTrue);
      await file.delete();
      expect(await file.exists(), isFalse);
      await app.delete();
    });
    test('getDownloadUrl encodes the file path', () async {
      var app = newFirebaseAppLocal();
      var fs = newFileSystemMemory();
      var storage = newStorageServiceFs(
        fileSystem: fs,
        basePath: '/base',
      ).storage(app);
      var bucket = storage.bucket('bkt');
      for (var name in ['a#1.png', 'what?.txt', 'p%20q.txt', 'a b.png']) {
        await bucket.file(name).writeAsString(name);
        var link = StorageFileRef('bkt', name).toLink().toString();
        var url = Uri.parse(await storage.ref(link).getDownloadUrl());
        expect(url.scheme, 'file');
        expect(url.toFilePath(windows: false), '/base/bkt/data/$name');
        expect(
          await fs.file(url.toFilePath(windows: false)).readAsString(),
          name,
        );
      }
      await app.delete();
    });
    test('getFiles empty prefix', () async {
      var app = newFirebaseAppLocal();
      var storageService = newStorageServiceFs(
        fileSystem: newFileSystemMemory(),
      );
      var bucket = storageService.storage(app).bucket();
      await bucket.file('a.txt').writeAsString('a');
      await bucket.file('dir/b.txt').writeAsString('b');

      Future<List<String>> names(String? prefix) async =>
          (await bucket.getFiles(
            GetFilesOptions(prefix: prefix),
          )).files.map((file) => file.name).toList();

      // An empty prefix (or '/') lists the whole bucket, like no prefix.
      expect(await names(null), ['a.txt', 'dir/b.txt']);
      expect(await names(''), ['a.txt', 'dir/b.txt']);
      expect(await names('/'), ['a.txt', 'dir/b.txt']);
      expect(await names('dir/'), ['dir/b.txt']);

      await app.delete();
    });
    test('getFiles string prefix and pages', () async {
      var app = newFirebaseAppLocal();
      var storageService = newStorageServiceFs(
        fileSystem: newFileSystemMemory(),
      );
      var bucket = storageService.storage(app).bucket();
      for (var name in [
        'dir/a.txt',
        'dir2/b.txt',
        'dirx.txt',
        'p/1',
        'p/2',
        'p/3',
        'p/4',
        'p/5',
        'p/sub/6',
      ]) {
        await bucket.file(name).writeAsString('-');
      }

      Future<List<String>> names(String prefix) async => (await bucket.getFiles(
        GetFilesOptions(prefix: prefix),
      )).files.map((file) => file.name).toList();

      // A plain string prefix, like Cloud Storage, not a folder.
      expect(await names('dir'), ['dir/a.txt', 'dir2/b.txt', 'dirx.txt']);
      expect(await names('di'), ['dir/a.txt', 'dir2/b.txt', 'dirx.txt']);
      expect(await names('dir/'), ['dir/a.txt']);
      expect(await names('/dir/'), ['dir/a.txt']);
      expect(await names('p/s'), ['p/sub/6']);
      expect(await names('none'), isEmpty);

      // Page by page, every file once, in order.
      var pages = <List<String>>[];
      GetFilesOptions? query = GetFilesOptions(
        prefix: 'p/',
        maxResults: 2,
        autoPaginate: false,
      );
      while (query != null) {
        var response = await bucket.getFiles(query);
        pages.add(response.files.map((file) => file.name).toList());
        query = response.nextQuery;
      }
      expect(pages, [
        ['p/1', 'p/2'],
        ['p/3', 'p/4'],
        ['p/5', 'p/sub/6'],
      ]);

      await app.delete();
    });
  });
}
