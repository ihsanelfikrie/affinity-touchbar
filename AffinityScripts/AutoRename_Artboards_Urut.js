'use strict';

// Auto-renames all Artboards in visual reading order (top-to-bottom rows, left-to-right)
// to Slide 01, Slide 02, ... and syncs Layers / Export order in 1 single undoable command.
(() => {
    const { Document } = require('/document.js');
    const { DocumentCommand, CompoundCommandBuilder, NodeMoveType } = require('/commands.js');
    const { NodeChildType } = require('affinity:dom');
    const { Selection } = require('/selections.js');

    const doc = Document.current;
    if (!doc) return;
    const artboards = Array.from(doc.artboards || []);
    if (artboards.length === 0) return;

    const sorted = artboards
        .map(ab => ({ ab, box: ab.node.getSpreadBaseBox() }))
        .sort((a, b) => {
            const rowTol = Math.min(a.box.height, b.box.height) * 0.45;
            if (Math.abs(a.box.y - b.box.y) > rowTol) return a.box.y - b.box.y;
            return a.box.x - b.box.x;
        });

    const padLen = Math.max(2, String(sorted.length).length);
    const builder = CompoundCommandBuilder.create();

    for (let i = 0; i < sorted.length; i++) {
        const label = 'Slide ' + String(i + 1).padStart(padLen, '0');
        builder.addCommand(
            DocumentCommand.createSetDescription(Selection.create(doc, sorted[i].ab.node), label)
        );
    }

    for (let i = 1; i < sorted.length; i++) {
        builder.addCommand(
            DocumentCommand.createMoveNodes(
                Selection.create(doc, sorted[i].ab.node),
                sorted[i - 1].ab.node,
                NodeMoveType.After,
                NodeChildType.Main
            )
        );
    }

    doc.executeCommand(builder.createCommand());
})();
