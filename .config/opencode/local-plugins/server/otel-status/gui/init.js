// The host entry: the window half of the desktop part. The logic lives in
// setup.js so tests can load it directly.
const plugin = require("@opencode/plugin");
const { setup } = require("./setup.js");

module.exports = plugin.defineWindow(setup);
