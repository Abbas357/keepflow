import 'dart:convert';
import 'dart:io';

/// After `flutter build web`: `dart tool/web_cache_bust.dart <build id>` versions the scripts, names the engine folder and the folder of parts, adds preloads and stamps sw.js.
void main(List<String> args) {
  final id = args.isNotEmpty ? args.first : DateTime.now().millisecondsSinceEpoch.toRadixString(36);
  const dir = 'build/web';
  // It is written into addresses, HTML and scripts as it is.
  if (!RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(id)) {
    stderr.writeln('The build id may hold only letters, digits, dots, dashes and underscores: $id');
    exit(1);
  }

  String edit(String text, String from, String to, String file) {
    if (!text.contains(from)) {
      stderr.writeln('$file: could not find $from');
      exit(1);
    }
    return text.replaceFirst(from, to);
  }

  final boot = File('$dir/flutter_bootstrap.js');
  var js = boot.readAsStringSync();
  js = edit(js, '"mainJsPath":"main.dart.js"', '"mainJsPath":"main.dart.js?v=$id"', 'flutter_bootstrap.js');

  final engine = RegExp(r'"engineRevision":"([0-9a-f]+)"').firstMatch(js)?.group(1);
  if (engine == null) {
    stderr.writeln('flutter_bootstrap.js: no engineRevision');
    exit(1);
  }
  final canvasKit = 'canvaskit-${engine.substring(0, 12)}';
  // A local build/web keeps the folder from an earlier run; CI starts clean.
  final old = Directory('$dir/$canvasKit');
  if (old.existsSync()) old.deleteSync(recursive: true);
  Directory('$dir/canvaskit').renameSync(old.path);
  js = edit(
    js,
    '_flutter.loader.load({',
    '_flutter.loader.load({\n  config: { canvasKitBaseUrl: "$canvasKit/" },',
    'flutter_bootstrap.js',
  );
  boot.writeAsStringSync(js);

  // The parts of the app fetched when first used keep their names from build to build. In a folder named after the build, a page of another build gets "not found" for them, never another build's file.
  final partsDir = 'parts-$id';
  for (final old in Directory(dir).listSync().whereType<Directory>()) {
    if (old.uri.pathSegments.lastWhere((s) => s.isNotEmpty).startsWith('parts-')) old.deleteSync(recursive: true);
  }
  Directory('$dir/$partsDir').createSync();
  final parts = <String>[];
  for (final file in Directory(dir).listSync().whereType<File>()) {
    final name = file.uri.pathSegments.last;
    if (!name.endsWith('.part.js')) continue;
    file.renameSync('$dir/$partsDir/$name');
    parts.add(name);
  }
  parts.sort();
  // What the app asks for only when it is needed (a type's icon, the logo on a PDF, the italic font) is kept for offline use too. Not the licences text, which no screen shows.
  final later = [
    for (final file in Directory('$dir/assets').listSync(recursive: true).whereType<File>())
      if (!file.path.endsWith('NOTICES')) Uri.encodeFull(file.path.substring(dir.length + 1).replaceAll(r'\', '/')),
    for (final name in parts) '$partsDir/$name',
  ]..sort();

  // Italic is drawn in one place: the app reads it after the first screen (lib/boot.dart), so the engine must not fetch it before the first frame.
  final fontList = File('$dir/assets/FontManifest.json');
  final families = jsonDecode(fontList.readAsStringSync()) as List;
  for (final family in families) {
    ((family as Map)['fonts'] as List).removeWhere((font) => (font as Map)['asset'] == lateFont);
  }
  fontList.writeAsStringSync(jsonEncode(families));

  final worker = File('$dir/sw.js');
  var sw = worker.readAsStringSync();
  sw = edit(sw, "'__BUILD_ID__'", "'$id'", 'sw.js');
  sw = edit(sw, "'__ENGINE_DIR__'", "'$canvasKit/'", 'sw.js');
  worker.writeAsStringSync(sw);

  // The notices plugin's worker opens the site's root and wakes any page of the address, and never brings it to the
  // front. Here it keeps to this app, which may be one of several under one address.
  final notices = File('$dir/assets/packages/flutter_local_notifications_web/web/notifications_service_worker.js');
  var nw = notices.readAsStringSync();
  const home = "new URL('../../../../', self.registration.scope)";
  nw = edit(
    nw,
    'let allClients = await allClientsPromise;',
    'let allClients = (await allClientsPromise).filter((c) => c.url.startsWith($home.href));',
    'notifications_service_worker.js',
  );
  nw = edit(nw, 'let url = `/?', 'let url = `\${$home.pathname}?', 'notifications_service_worker.js');
  nw = edit(
    nw,
    'await client.postMessage(message);',
    'await client.postMessage(message);\n    if (!message.action) await client.focus().catch(() => {});',
    'notifications_service_worker.js',
  );
  notices.writeAsStringSync(nw);

  final index = File('$dir/index.html');
  var html = index.readAsStringSync();
  html = edit(html, 'src="flutter_bootstrap.js"', 'src="flutter_bootstrap.js?v=$id"', 'index.html');
  html = edit(html, 'href="manifest.json"', 'href="manifest.json?v=$id"', 'index.html');
  html = edit(html, '<!-- FAST_START -->', fastStart(id, '$canvasKit/', fonts(dir), '$partsDir/', later), 'index.html');
  index.writeAsStringSync(html);

  File('$dir/build_id.txt').writeAsStringSync(id);
  stdout.writeln(
    'Web build $id: scripts versioned, engine files in $canvasKit/, ${parts.length} parts in $partsDir/, preloads and sw.js ready',
  );
}

const lateFont = 'assets/fonts/roboto-italic.ttf';

List<String> fonts(String dir) {
  final manifest = jsonDecode(File('$dir/assets/FontManifest.json').readAsStringSync()) as List;
  return [
    for (final family in manifest)
      for (final font in (family as Map)['fonts'] as List)
        'assets/${Uri.encodeFull((font as Map)['asset'] as String)}',
  ];
}

String fastStart(String id, String engineDir, List<String> fonts, String partsDir, List<String> later) {
  final preloads = [
    '<link rel="preload" href="main.dart.js?v=$id" as="script">',
    '<link rel="preload" href="assets/FontManifest.json" as="fetch" crossorigin>',
    for (final font in fonts) '<link rel="preload" href="$font" as="fetch" crossorigin>',
    '<link rel="preload" href="assets/assets/brand/logo.svg" as="fetch" crossorigin>',
  ].join('\n  ');
  final script = _script
      .replaceFirst('__BUILD_ID__', id)
      .replaceFirst('__ENGINE_DIR__', engineDir)
      .replaceFirst('__PARTS_DIR__', partsDir)
      .replaceFirst("'__LATER__'", jsonEncode(later));
  return '$preloads\n  <script>$script  </script>';
}

const _script = r'''

    (() => {
      const build = '__BUILD_ID__', engine = '__ENGINE_DIR__';
      const partsDir = '__PARTS_DIR__', later = '__LATER__';

      // The engine: Chrome and its relatives take the smaller one. The
      // same test as flutter.js, so this is the file it will ask for.
      const blink = navigator.vendor === 'Google Inc.' || navigator.userAgent.includes('Edg/');
      const small = blink && typeof ImageDecoder !== 'undefined' &&
        typeof Intl.v8BreakIterator !== 'undefined' && typeof Intl.Segmenter !== 'undefined';
      const kit = engine + (small ? 'chromium/' : '');
      const start = (rel, href, as) => {
        const link = document.createElement('link');
        link.rel = rel;
        link.href = href;
        if (as) {
          link.as = as;
          link.crossOrigin = 'anonymous';
        }
        document.head.append(link);
        return new Promise((done) => {
          link.addEventListener('load', done);
          link.addEventListener('error', done);
        });
      };
      start('modulepreload', kit + 'canvaskit.js');
      // flutter_bootstrap.js fetches the database's files after this.
      window.keepFlowEngineFetched = start('preload', kit + 'canvaskit.wasm', 'fetch');

      // The app asks here for each part it fetches when first used
      // (dart2js's own hook). They are in this build's folder.
      window.dartDeferredLibraryLoader = (uri, loaded, failed) => {
        const script = document.createElement('script');
        script.src = new URL(partsDir + uri.slice(uri.lastIndexOf('/') + 1), document.baseURI).href;
        script.addEventListener('load', () => loaded());
        script.addEventListener('error', (e) => failed(e));
        document.head.append(script);
      };

      const workers = navigator.serviceWorker;

      // "Reload" in the app, when a newer build is live. The new service
      // worker has to take over first, or the old build would load again.
      window.keepFlowReload = async () => {
        try {
          const registration = await workers?.getRegistration();
          if (registration) {
            await Promise.race([
              (async () => {
                await registration.update();
                const next = registration.installing ?? registration.waiting;
                if (!next) return;
                await new Promise((done) => {
                  const check = () => ['activated', 'redundant'].includes(next.state) && done();
                  next.addEventListener('statechange', check);
                  check();
                });
              })(),
              new Promise((done) => setTimeout(done, 8000)),
            ]);
          }
        } catch (_) {
          // Reload anyway.
        }
        location.reload();
      };

      if (!workers) return;
      // A first visit loads without a service worker. Once it is running,
      // tell it what was loaded so it keeps those files too (see sw.js).
      const firstVisit = !workers.controller;
      // The app marks the moment Home can be used (lib/boot.dart).
      const homeUp = new Promise((done) => {
        try {
          new PerformanceObserver((list, observer) => {
            if (!list.getEntriesByName('keepflow-ready').length) return;
            observer.disconnect();
            done();
          }).observe({ type: 'mark', buffered: true });
        } catch (_) {
          // A browser that cannot watch for marks: long enough for most starts.
          setTimeout(done, 15000);
        }
      });
      // After the first frame, so it does not compete with the app's code.
      window.addEventListener('flutter-first-frame', async () => {
        try {
          await workers.register('sw.js');
          const registration = await workers.ready;
          await homeUp;
          await new Promise((done) => setTimeout(done, 1500));
          const loaded = !firstVisit ? [] : performance.getEntriesByType('resource')
            .map((entry) => entry.name)
            .filter((name) => name.startsWith(registration.scope));
          // And every file the app asks for only when it is needed, so
          // every part of the app opens with no connection from the next
          // visit on. Those already kept are not fetched again.
          const rest = later.map((file) => new URL(file, document.baseURI).href);
          registration.active?.postMessage({ build, seed: [...new Set([...loaded, ...rest])] });
        } catch (_) {
          // No service worker here (private browsing): the app works without.
        }
      }, { once: true });
    })();
''';
