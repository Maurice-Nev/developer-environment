// devenv tools: a button next to Project Manager's "Open in New Window" that
// opens the entry in the current window. It runs the command Project Manager
// itself runs when you click an entry's name, with that entry's arguments.
const vscode = require("vscode");

function activate(context) {
  context.subscriptions.push(
    vscode.commands.registerCommand("devenv.projectManager.openHere", async (node) => {
      const args = node && node.command && node.command.arguments;
      if (!Array.isArray(args) || args.length === 0) {
        vscode.window.showWarningMessage("devenv: this entry has no project to open");
        return;
      }
      await vscode.commands.executeCommand("_projectManager.open", ...args);
    })
  );
}

function deactivate() {}

module.exports = { activate, deactivate };
