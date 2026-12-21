{{flutter_js}}
{{flutter_build_config}}

// Moves the loading bar in index.html as Flutter starts up.
const progress = window.splashProgress ?? (() => {});
progress(25, 55);

_flutter.loader.load({
  onEntrypointLoaded: async (engineInitializer) => {
    progress(60, 82);
    // The database, which a worker asks for once the app is running. Not
    // before the app's code and the engine have arrived (the page tells,
    // in a deploy): on a slow connection it would only hold them up.
    (window.cashFlowEngineFetched ?? Promise.resolve()).then(() => {
      for (const file of ['sqflite_sw.js', 'sqlite3.wasm']) {
        fetch(file).then((r) => r.arrayBuffer()).catch(() => {});
      }
    });
    const appRunner = await engineInitializer.initializeEngine();
    // Stops at 85%: the app's own loading screen continues from there.
    progress(85, 85);
    await appRunner.runApp();
  },
});
