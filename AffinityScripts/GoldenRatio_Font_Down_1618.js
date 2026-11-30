'use strict';

// Divides font size of selected text node(s) by Golden Ratio (/ 1.618).
// Example: 10 pt / 1.618 = 6.18 pt; then * 1.618 returns cleanly to 10 pt.
(() => {
    const { Document } = require('/document.js');
    const { StoryDelta, GlyphAttDoubleType } = require('/storydelta.js');
    const { Selection, TextSelection } = require('/selections.js');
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

    for (const node of nodes) {
        const story = node.storyInterface.story;
        if (story.length <= 0) continue;
        const curPx = story.getGlyphAtts(0).height;
        const curPt = curPx * pxToPt;
        const targetPt = Math.max(1, snapSize(curPt / 1.618));
        const targetPx = targetPt / pxToPt;
        const sel = Selection.create(doc, node);
        sel.addSubSelectionForNode(node, TextSelection.create([node.storyInterface.storyRange]));
        doc.formatText(StoryDelta.createGlyphDouble(GlyphAttDoubleType.Height, targetPx), sel);
    }
})();
