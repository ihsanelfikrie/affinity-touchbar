'use strict';

// Multiplies font size of selected text node(s) by Golden Ratio (1.618).
(() => {
    const { Document } = require('/document.js');
    const { StoryDelta, GlyphAttDoubleType } = require('/storydelta.js');
    const { Selection, TextSelection } = require('/selections.js');

    const doc = Document.current;
    if (!doc) return;
    const nodes = doc.selection.nodes.filter(n => n.isTextNode).toArray();
    if (nodes.length === 0) return;

    for (const node of nodes) {
        const story = node.storyInterface.story;
        if (story.length <= 0) continue;
        const curPt = story.getGlyphAtts(0).height;
        const targetPt = Math.max(1, Math.round((curPt * 1.618) * 10) / 10);
        const sel = Selection.create(doc, node);
        sel.addSubSelectionForNode(node, TextSelection.create([node.storyInterface.storyRange]));
        doc.formatText(StoryDelta.createGlyphDouble(GlyphAttDoubleType.Height, targetPt), sel);
    }
})();
