'use strict';

// Arranges all existing Artboards into tidy spaced rows (100px horizontal gap, 180px row gap),
// renames them sequentially (Slide 01, Slide 02, ...), and syncs Layers / Export order.
(() => {
    const { Document } = require('/document.js');
    const { DocumentCommand, CompoundCommandBuilder, NodeMoveType } = require('/commands.js');
    const { NodeChildType } = require('affinity:dom');
    const { Transform } = require('/geometry.js');
    const { Selection } = require('/selections.js');

    const doc = Document.current;
    if (!doc) return;
    const artboards = Array.from(doc.artboards || []);
    if (artboards.length === 0) return;

    const hGap = 100;
    const vGap = 180;

    const items = artboards
        .map(ab => ({ ab, box: ab.node.getSpreadBaseBox() }))
        .sort((a, b) => {
            const rowTol = Math.min(a.box.height, b.box.height) * 0.45;
            if (Math.abs(a.box.y - b.box.y) > rowTol) return a.box.y - b.box.y;
            return a.box.x - b.box.x;
        });

    // Group into horizontal rows preserving visual top-to-bottom bands
    const rows = [];
    for (const item of items) {
        const lastRow = rows[rows.length - 1];
        if (!lastRow) {
            rows.push([item]);
        } else {
            const ref = lastRow[0].box;
            const rowTol = Math.min(ref.height, item.box.height) * 0.45;
            if (Math.abs(item.box.y - ref.y) <= rowTol) {
                lastRow.push(item);
            } else {
                rows.push([item]);
            }
        }
    }

    const startX = Math.round(rows[0][0].box.x);
    let cursorY = Math.round(rows[0][0].box.y);

    const builder = CompoundCommandBuilder.create();
    const padLen = Math.max(2, String(items.length).length);
    let seqIdx = 0;
    const orderedNodes = [];

    for (const row of rows) {
        row.sort((a, b) => a.box.x - b.box.x);
        let cursorX = startX;
        let maxRowH = 0;

        for (const item of row) {
            const dx = cursorX - item.box.x;
            const dy = cursorY - item.box.y;
            if (Math.abs(dx) > 0.5 || Math.abs(dy) > 0.5) {
                builder.addCommand(
                    DocumentCommand.createTransform(
                        Selection.create(doc, item.ab.node),
                        Transform.createTranslate(dx, dy)
                    )
                );
            }
            seqIdx += 1;
            const label = 'Slide ' + String(seqIdx).padStart(padLen, '0');
            builder.addCommand(
                DocumentCommand.createSetDescription(Selection.create(doc, item.ab.node), label)
            );
            orderedNodes.push(item.ab.node);
            cursorX += item.box.width + hGap;
            if (item.box.height > maxRowH) maxRowH = item.box.height;
        }
        cursorY += maxRowH + vGap;
    }

    for (let i = 1; i < orderedNodes.length; i++) {
        builder.addCommand(
            DocumentCommand.createMoveNodes(
                Selection.create(doc, orderedNodes[i]),
                orderedNodes[i - 1],
                NodeMoveType.After,
                NodeChildType.Main
            )
        );
    }

    doc.executeCommand(builder.createCommand());
})();
