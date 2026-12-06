// DualPane example plugin (plugin API 1, see docs/adr/0016-plugins-on-javascriptcore.md).
//
// Install: copy this folder to ~/Library/Application Support/DualPane/Plugins/example,
// then Settings ▸ Plugins ▸ Reload and turn "Example Plugin" on.
//
// Every command gets a read-only context:
//   ctx.activePane.path   the active pane's folder
//   ctx.otherPane.path    the other pane's folder
//   ctx.selection         selected paths (or the item under the cursor)
// File operations are only requests: DualPane runs them after the command returns, through its
// operation queue (progress, conflict questions, Trash, Undo). If the command throws or runs
// longer than the time limit, none of them run.

"use strict";

function baseName(path) {
  return path.substring(path.lastIndexOf("/") + 1);
}

dualpane.registerCommand("showSelection", function (ctx) {
  if (ctx.selection.length === 0) {
    dualpane.showMessage("Nothing is selected in " + ctx.activePane.path);
    return;
  }
  dualpane.showMessage(ctx.selection.length + " selected:\n" + ctx.selection.map(baseName).join("\n"));
});

dualpane.registerCommand("datedFolder", function () {
  var today = new Date();
  var pad = function (n) { return (n < 10 ? "0" : "") + n; };
  // A relative path is created in the active pane's folder.
  dualpane.mkdir(today.getFullYear() + "-" + pad(today.getMonth() + 1) + "-" + pad(today.getDate()));
});

dualpane.registerCommand("copyOver", function (ctx) {
  if (ctx.selection.length === 0) {
    throw new Error("Select something first.");
  }
  // Without a folder, copies go to the other pane's folder. Existing names still ask what to do.
  dualpane.copy(ctx.selection);
});
