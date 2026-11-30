'use strict';

// Duplicates selected text node(s) below the original and divides font size by Golden Ratio (/ 1.618).
// Example: 10 pt -> duplicate at 6.18 pt (and * 1.618 scales cleanly back to 10 pt).
(() => {
    const { Document } = require('/document.js');
    const { DocumentCommand } = require('/commands.js');
    const { StoryDelta, GlyphAttDoubleType } = require('/storydelta.js');
    const { Selection, TextSelection } = require('/selections.js');
    const { Transform } = require('/geometry.js');
    const { UnitType } = require('/units.js');

    const doc = Document.current;
    if (!doc) return;
    const nodes = doc.selection.nodes.filter(n => n.isTextNode).toArray();
    if (nodes.length === 0) return;

    const pxToPt = doc.unitValueConverter.getConversionFactor(UnitType.Pixel, UnitType.Point);
    const snapSize = (valPt) => {
        const nearest = Math.round(valPt);
        if (Math.abs(valPt - nearest) <= 0.03) return nearest;
        return Math.round(valPt * 100) / 100;
    };

    for (const orig of nodes) {
        const box = orig.spreadVisibleBox;
        const offsetY = Math.max(16, box.height * 1.15);
        const dupCmd = DocumentCommand.createTransform(
            Selection.create(doc, orig),
            Transform.createTranslate(0, offsetY),
            { duplicateNodes: true }
        );
        doc.executeCommand(dupCmd, false);
        const nn = dupCmd.newNodes;
        const dup = nn.toArray ? nn.toArray()[0] : (nn[0] || nn);
        if (!dup) continue;

        const story = dup.storyInterface.story;
        if (story.length <= 0) continue;
        const curPx = story.getGlyphAtts(0).height;
        const curPt = curPx * pxToPt;
        const targetPt = Math.max(1, snapSize(curPt / 1.618));
        const targetPx = targetPt / pxToPt;
        const sel = Selection.create(doc, dup);
        sel.addSubSelectionForNode(dup, TextSelection.create([dup.storyInterface.storyRange]));
        doc.formatText(StoryDelta.createGlyphDouble(GlyphAttDoubleType.Height, targetPx), sel);
    }
})();
