const fs = require("node:fs");

let parse;
let printParseErrorCode;
try {
  ({ parse, printParseErrorCode } = require("jsonc-parser"));
} catch (error) {
  if (error && error.code === "MODULE_NOT_FOUND") {
    console.error(
      "jsonc-parser is not installed; run: npm ci --ignore-scripts --prefix ~/.config/yadm/scripts",
    );
    process.exit(1);
  }
  throw error;
}

const errors = [];
parse(fs.readFileSync(process.argv[2], "utf8"), errors, {
  allowTrailingComma: true,
});
for (const error of errors) {
  console.error(
    `${printParseErrorCode(error.error)} at offset ${error.offset}`,
  );
}
process.exitCode = errors.length ? 1 : 0;
