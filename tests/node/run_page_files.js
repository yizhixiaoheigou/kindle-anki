// The page's own script with a stub of the browser: which file ends up in the
// pack when files are changed while others are read or converted.
//   node run_page_files.js    (driven by tests/test_kindle_web_converter.py)
const assert = require("assert");
const fs = require("fs");
const path = require("path");
const vm = require("vm");

const elements = {};
function element(id) {
    return elements[id] || (elements[id] = {
        value: "", textContent: "", innerHTML: "", disabled: false, dataset: {}, style: {},
        classList: { add() {}, remove() {}, toggle() {} },
        setAttribute() {}, removeAttribute() {}, scrollIntoView() {}, focus() {}, addEventListener() {},
    });
}
const readers = {};
class FileReader {
    readAsArrayBuffer(file) {
        this.result = new ArrayBuffer(8);
        new Uint8Array(this.result)[0] = file.mark;
        readers[file.name] = () => this.onload();
    }
}
const model = { id: 1, name: "Basic", kind: "short_answer", fields: ["Front", "Back"], sample: ["q", "a"], front: [], back: [] };
let release;
const converter = {
    formulasToHtml: (text) => text,
    inspectApkg: (bytes) => Promise.resolve({ models: [model], decks: [], deck_names: [], title: "deck " + bytes[0], card_count: 1 }),
    importApkg: (bytes, name) => new Promise((resolve) => { release = () => resolve({ title: name, cards: [{}], from: bytes[0] }); }),
    openArchive: (bytes, name) => ({ from: bytes[0], name }),
    writeKindleBundle: (pack, archive, options) => Promise.resolve({ pack, archive, options }),
};
const page = { KindleApkg: {}, KindleAnkiConvert: converter, KINDLE_ANKI_STANDALONE: true, addEventListener() {}, setTimeout };
const source = fs.readFileSync(path.join(__dirname, "../../plugin/kindleanki.koplugin/web/app.js"), "utf8");
assert(source.includes("    init();"));
vm.runInNewContext(source.replace("    init();", "    init();\n    window.probe = { onFile, state, convert, setBusy, markChanged };"), {
    window: page, location: { protocol: "file:" }, FileReader, Uint8Array, console, setTimeout, clearTimeout,
    navigator: { userAgent: "" }, document: { addEventListener() {}, getElementById: element, createElement: () => element("new") },
});
const { onFile, state, convert, setBusy, markChanged } = page.probe;
const settled = () => new Promise(setImmediate);
const a = { name: "A.apkg", size: 8, mark: 1 }, b = { name: "B.apkg", size: 8, mark: 2 };

(async function () {
    // The larger file chosen first is read last.
    onFile(a);
    onFile(b);
    readers["B.apkg"]();
    await settled();
    readers["A.apkg"]();
    await settled();
    assert.deepStrictEqual([state.fileName, state.bytes[0]], ["B.apkg", 2]);
    state.fields[0].front = [0];
    state.fields[0].back = [1];

    // No other file while one is converted; what is changed meanwhile only
    // asks for another conversion.
    let work = convert();
    setBusy("converting");
    onFile(a);
    assert.strictEqual(state.fileName, "B.apkg");
    markChanged();
    release();
    let bundle = await work;
    assert.deepStrictEqual([bundle.pack.from, bundle.archive.from, bundle.options.fileName], [2, 2, "B.apkg"]);
    assert.strictEqual(state.bundleStale, true);

    // Even if the page's state were changed, a pack comes from one file.
    work = convert();
    state.bytes = new Uint8Array([1]);
    state.fileName = "A.apkg";
    release();
    bundle = await work;
    assert.deepStrictEqual([bundle.pack.from, bundle.archive.from, bundle.options.fileName], [2, 2, "B.apkg"]);
    console.log("ALL OK");
})().catch((error) => { console.error(error); process.exitCode = 1; });
