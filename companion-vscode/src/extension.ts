// The bridge between the Waybook PC companion and GitHub Copilot: a small server on
// 127.0.0.1 that hands a prompt to a Copilot chat model through VS Code's language model API
// and returns the answer. Only the companion, which reads the token from
// ~/.waybook/vscode-bridge.json (same user), can call it. The companion shows the user
// exactly what it sends before it sends anything.

import * as crypto from "crypto";
import * as fs from "fs";
import * as http from "http";
import * as os from "os";
import * as path from "path";
import * as vscode from "vscode";

const infoFile = path.join(os.homedir(), ".waybook", "vscode-bridge.json");

export function activate(context: vscode.ExtensionContext) {
  const port = vscode.workspace.getConfiguration("waybook").get<number>("bridge.port", 47619);
  const token = crypto.randomBytes(16).toString("hex");
  const status = vscode.window.createStatusBarItem(vscode.StatusBarAlignment.Right, 10);
  status.command = "waybook.bridge.status";
  let state = "starting";

  const reply = (res: http.ServerResponse, code: number, body: object) => {
    const data = Buffer.from(JSON.stringify(body), "utf8");
    res.writeHead(code, { "Content-Type": "application/json; charset=utf-8", "Content-Length": data.length });
    res.end(data);
  };

  const server = http.createServer((req, res) => {
    if (req.method !== "POST" || req.url !== "/complete") return reply(res, 404, { error: "not found" });
    if (req.headers["x-waybook-token"] !== token) return reply(res, 403, { error: "wrong token" });
    const chunks: Buffer[] = [];
    let size = 0;
    req.on("data", (c: Buffer) => {
      size += c.length;
      if (size > 2_000_000) req.destroy();
      else chunks.push(c);
    });
    req.on("end", async () => {
      try {
        const { prompt } = JSON.parse(Buffer.concat(chunks).toString("utf8")) as { prompt?: string };
        if (!prompt) return reply(res, 400, { error: "no prompt" });
        const [model] = await vscode.lm.selectChatModels({ vendor: "copilot" });
        if (!model) return reply(res, 503, { error: "No GitHub Copilot model is available in VS Code." });
        const cancel = new vscode.CancellationTokenSource();
        const timer = setTimeout(() => cancel.cancel(), 170_000);
        const response = await model.sendRequest(
          [vscode.LanguageModelChatMessage.User(prompt)],
          { justification: "Waybook suggests topic labels for your work descriptions." },
          cancel.token,
        );
        let text = "";
        for await (const part of response.text) text += part;
        clearTimeout(timer);
        reply(res, 200, { text, model: model.name });
      } catch (e) {
        const message = e instanceof vscode.LanguageModelError ? `${e.message} (${e.code})` : String(e);
        reply(res, 500, { error: message });
      }
    });
  });

  server.on("error", (e: NodeJS.ErrnoException) => {
    // Another VS Code window already runs the bridge.
    state = e.code === "EADDRINUSE" ? "running in another window" : `not running: ${e.message}`;
    status.text = "$(plug) Waybook";
    status.tooltip = `Waybook bridge ${state}`;
    status.show();
  });

  server.listen(port, "127.0.0.1", () => {
    fs.mkdirSync(path.dirname(infoFile), { recursive: true });
    fs.writeFileSync(infoFile, JSON.stringify({ port, token, pid: process.pid }), { mode: 0o600 });
    state = `ready on 127.0.0.1:${port}`;
    status.text = "$(plug) Waybook";
    status.tooltip = `Waybook bridge ${state}`;
    status.show();
  });

  context.subscriptions.push(
    status,
    vscode.commands.registerCommand("waybook.bridge.status", () => {
      vscode.window.showInformationMessage(`Waybook bridge ${state}. It only answers the Waybook companion on this computer.`);
    }),
    {
      dispose: () => {
        server.close();
        try {
          const info = JSON.parse(fs.readFileSync(infoFile, "utf8"));
          if (info.token === token) fs.unlinkSync(infoFile);
        } catch {
          // already gone
        }
      },
    },
  );
}

export function deactivate() {}
