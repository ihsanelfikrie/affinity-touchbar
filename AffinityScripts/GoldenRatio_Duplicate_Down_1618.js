'use strict';

// Duplicates selected text node(s) below the original and divides font size by Golden Ratio (1.618).
(() => {
    const { Document } = require('/document.js');
    const { DocumentCommand } = require('/commands.js');
    const { StoryDelta, GlyphAttDoubleType } = require('/storydelta.js');
    const { Selection, TextSelection } = require('/selections.js');
    const { Transform } = require('/geometry.js');

    const doc = Document.current;
    if (!doc) return;
    const nodes = doc.selection.nodes.filter(n => n.isTextNode).toArray();
    if (nodes.length === 0) return;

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
        const curPt = story.getGlyphAtts(0).height;
        const targetPt = Math.max(1, Math.round((curPt / 1.618) * 10) / 10);
        const sel = Selection.create(doc, dup);
        sel.addSubSelectionForNode(dup, TextSelection.create([dup.storyInterface.storyRange]));
        doc.formatText(StoryDelta.createGlyphDouble(GlyphAttDoubleType.Height, targetPt), sel);
    }
})();
