#target illustrator

// Zero-Python, zero-WSL2 read-only auditor for Adobe Illustrator (.ai).
// Run via File -> Scripts -> Other Script... (Ctrl+F12 / Cmd+F12).
// Prompts for a folder containing .ai files (or audits open documents if canceled)
// and writes a UTF-8 JSON audit report without modifying or saving any .ai file.
(function () {
    function esc(s) {
        return '"' + String(s).replace(/\\/g, "\\\\").replace(/"/g, '\\"')
            .replace(/\r/g, "\\r").replace(/\n/g, "\\n").replace(/\t/g, "\\t") + '"';
    }
    function ser(v) {
        if (v === null || v === undefined) return "null";
        var t = typeof v;
        if (t === "number" || t === "boolean") return String(v);
        if (t === "string") return esc(v);
        if (v instanceof Array) {
            var a = [];
            for (var i = 0; i < v.length; i++) a.push(ser(v[i]));
            return "[" + a.join(",") + "]";
        }
        var o = [];
        for (var k in v) {
            if (v.hasOwnProperty(k)) o.push(esc(k) + ":" + ser(v[k]));
        }
        return "{" + o.join(",") + "}";
    }

    function auditDoc(doc) {
        var frames = [];
        var fontsUsed = {};
        var overMerged = [];
        var distorted = [];
        for (var i = 0; i < doc.textFrames.length; i++) {
            var tf = doc.textFrames[i];
            if (tf.hidden) continue;
            var raw = tf.contents.replace(/[\r\n]+$/, "");
            var m = tf.matrix;
            var ang = Math.round(Math.atan2(m.mValueB, m.mValueA) * 1800 / Math.PI) / 10;
            var anc = null;
            try { anc = [Math.round(tf.anchor[0] * 100) / 100, Math.round(tf.anchor[1] * 100) / 100]; } catch (e0) {}
            var b = tf.geometricBounds;
            var breaks = [];
            var firstFont = "";
            var firstSize = 0;
            var hasDistort = false;
            var cLen = tf.characters.length;
            for (var c = 0; c < cLen; c++) {
                var ca = tf.characters[c].characterAttributes;
                var fn = "";
                try { fn = ca.textFont ? ca.textFont.name : ""; } catch (e1) {}
                if (c === 0) {
                    firstFont = fn;
                    try { firstSize = Math.round(ca.size * 100) / 100; } catch (e2) {}
                }
                if (fn) fontsUsed[fn] = (fontsUsed[fn] || 0) + 1;
                try {
                    if (Math.abs(ca.horizontalScale - 100) > 0.5 || Math.abs(ca.verticalScale - 100) > 0.5) {
                        hasDistort = true;
                    }
                } catch (e3) {}
                if (c < cLen - 1) {
                    try {
                        if (Math.abs(ca.tracking) >= 250) {
                            breaks.push({ afterIdx: c, tracking: Math.round(ca.tracking) });
                        }
                    } catch (e4) {}
                }
            }
            if (hasDistort) distorted.push({ idx: i, text: raw });
            if (breaks.length > 0 || /[ ]{5,}/.test(raw)) {
                overMerged.push({ idx: i, text: raw, angle: ang, breaks: breaks });
            }
            frames.push({
                idx: i,
                kind: "" + tf.kind,
                text: raw,
                angle: ang,
                anc: anc,
                bounds: [Math.round(b[0] * 100) / 100, Math.round(b[1] * 100) / 100, Math.round(b[2] * 100) / 100, Math.round(b[3] * 100) / 100],
                font: firstFont,
                size: firstSize
            });
        }
        return {
            name: doc.name,
            textFrameCount: doc.textFrames.length,
            fontsUsed: fontsUsed,
            overMerged: overMerged,
            distorted: distorted,
            frames: frames
        };
    }

    var folder = Folder.selectDialog("Select folder containing .ai figures (Cancel = audit open documents)");
    var prevLevel = app.userInteractionLevel;
    app.userInteractionLevel = UserInteractionLevel.DONTDISPLAYALERTS;
    var report = { illustratorVersion: app.version, files: {}, errors: [] };
    var outDir = folder ? folder.fsName : Folder.desktop.fsName;

    try {
        var openMap = {};
        for (var d = 0; d < app.documents.length; d++) {
            try { openMap[app.documents[d].fullName.fsName.toLowerCase()] = app.documents[d]; } catch (oe) {}
        }
        if (folder) {
            var aiFiles = folder.getFiles("*.ai");
            for (var f = 0; f < aiFiles.length; f++) {
                var fObj = aiFiles[f];
                if (!(fObj instanceof File)) continue;
                var key = fObj.fsName.toLowerCase();
                var wasOpen = !!openMap[key];
                var doc = null;
                try {
                    doc = wasOpen ? openMap[key] : app.open(fObj);
                    report.files[fObj.displayName] = auditDoc(doc);
                } catch (fe) {
                    report.errors.push(fObj.displayName + ": " + fe.toString());
                } finally {
                    if (doc && !wasOpen) {
                        try { doc.close(SaveOptions.DONOTSAVECHANGES); } catch (ce) {}
                    }
                }
            }
        } else {
            for (var j = 0; j < app.documents.length; j++) {
                report.files[app.documents[j].name] = auditDoc(app.documents[j]);
            }
        }
    } finally {
        app.userInteractionLevel = prevLevel;
    }

    var outFile = new File(outDir + "/ai_illustrator_audit.json");
    outFile.encoding = "UTF-8";
    outFile.open("w");
    outFile.write(ser(report));
    outFile.close();
    alert("Read-only audit saved to:\n" + outFile.fsName);
})();
