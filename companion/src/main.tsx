import { render } from "preact";
import { App } from "./app";
import { Prompt } from "./prompt";

// One bundle, two windows: the main window and the small prompt (index.html#prompt).
const root = document.getElementById("app")!;
if (location.hash === "#prompt") {
  document.body.classList.add("prompt-body");
  render(<Prompt />, root);
} else {
  render(<App />, root);
}
