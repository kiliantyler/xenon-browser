// Builds xenonbrowser.com into dist/: each page in src/ wrapped in src/layout.html, beside the other files in src/.
import { cpSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

const source = (name) => fileURLToPath(new URL(`src/${name}`, import.meta.url));

const pages = {
  "index.html": {
    title: "Xenon Browser",
    description: "A private web browser for iPhone, iPad, and Duo that blocks ads and trackers on your device.",
  },
  "privacy.html": {
    title: "Privacy policy · Xenon Browser",
    description: "What Xenon Browser keeps on your device and what it sends, and to whom.",
    current: "privacy",
  },
  "support.html": {
    title: "Support · Xenon Browser",
    description: "Help with Xenon Browser, and where to report a problem.",
    current: "support",
  },
};

export function build(output) {
  rmSync(output, { recursive: true, force: true });
  // Everything in src/ but the pages and their layout is served as it is.
  cpSync(source(""), output, { recursive: true, filter: (path) => !path.endsWith(".html") });
  const layout = readFileSync(source("layout.html"), "utf8");
  for (const [file, page] of Object.entries(pages)) {
    // A page is what goes on the dark band under the header, then what follows it.
    const [hero, content] = readFileSync(source(file), "utf8").split("<!--main-->\n").map((part) => part.trimEnd());
    let html = layout
      .replaceAll("{{title}}", page.title)
      .replaceAll("{{description}}", page.description)
      .replace("{{hero}}", () => hero)
      .replace("{{content}}", () => content);
    if (page.current) html = html.replace(`href="/${page.current}"`, `href="/${page.current}" aria-current="page"`);
    writeFileSync(`${output}/${file}`, html);
  }
}

// Run as a command, not when the test imports it.
if (process.argv[1] === fileURLToPath(import.meta.url)) build(fileURLToPath(new URL("dist", import.meta.url)));
