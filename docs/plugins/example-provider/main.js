// DualPane example provider plugin (plugin API 1, see docs/plugins/provider-api.md and
// docs/adr/0019-javascript-file-system-providers.md).
//
// It shows a file system served by an imaginary HTTPS API at files.example.com. Copy the folder to
// ~/Library/Application Support/DualPane/Plugins/example-provider, point BASE and "hosts" at your
// own service, then Settings ▸ Plugins ▸ Reload, turn it on (you'll be shown the hosts it may
// reach) and enter the API token. "Example Files" then appears in the sidebar.
//
// The API it expects (all JSON unless noted; errors are { "error": "<code>", "message": "…" } where
// <code> is one of DualPane's codes: notFound, alreadyExists, notADirectory, isADirectory,
// directoryNotEmpty, permissionDenied):
//   GET    /v1/stat?path=P                    → { name, type: "file" | "folder", size, modified }
//   GET    /v1/list?path=P[&cursor=C]         → { entries: [entry…], next: "C2" | null }
//   GET    /v1/content?path=P  Range: bytes=a-b → the bytes (206), or 416 past the end
//   POST   /v1/folders   { path }
//   POST   /v1/move      { from, to }
//   POST   /v1/delete    { path, recursive }
//   POST   /v1/uploads   { path, overwrite }  → { id }   (staged; invisible until committed)
//   PUT    /v1/uploads/ID?offset=N  body = bytes
//   POST   /v1/uploads/ID/commit              (publishes the file atomically)
//   DELETE /v1/uploads/ID                     (throws the staged data away)

"use strict";

var BASE = "https://files.example.com/v1";

// The token never reaches this script: DualPane replaces the placeholder with the Keychain value,
// and only for requests to the hosts the manifest binds the secret to.
var AUTH = "Bearer {{secret:token}}";

function query(path) {
  return encodeURIComponent(path);
}

// Turns an error response into an Error whose `code` DualPane understands.
function failure(response) {
  var info = {};
  try {
    info = response.json();
  } catch (e) {
    // Not JSON: keep the status only.
  }
  return dualpane.error(info.error || "failed", info.message || "HTTP " + response.status);
}

async function request(method, path, options) {
  options = options || {};
  var headers = { Authorization: AUTH };
  var body = options.bytes;
  if (options.json !== undefined) {
    headers["Content-Type"] = "application/json";
    body = JSON.stringify(options.json);
  }
  if (options.range) {
    headers.Range = options.range;
  }
  var response = await dualpane.fetch(BASE + path, { method: method, headers: headers, body: body });
  if (response.status >= 400 && !(options.allow || []).includes(response.status)) {
    throw failure(response);
  }
  return response;
}

function entry(item) {
  return {
    name: item.name,
    kind: item.type === "folder" ? "directory" : "file",
    size: item.type === "folder" ? null : item.size,
    modified: item.modified || null
  };
}

dualpane.registerProvider("files", {
  // Required: one page of a folder. Return an array, or { items, cursor } to be called again
  // with that cursor for the next page.
  list: async function (path, cursor) {
    var url = "/list?path=" + query(path) + (cursor ? "&cursor=" + query(cursor) : "");
    var data = (await request("GET", url)).json();
    return { items: data.entries.map(entry), cursor: data.next || null };
  },

  // Required: one item's metadata (throw a "notFound" error, or return null, if it's missing).
  stat: async function (path) {
    return entry((await request("GET", "/stat?path=" + query(path))).json());
  },

  // Required: up to `length` bytes from `offset`. Fewer bytes (or none) means the end of the file.
  read: async function (path, offset, length) {
    var response = await request("GET", "/content?path=" + query(path), {
      range: "bytes=" + offset + "-" + (offset + length - 1),
      allow: [416]
    });
    if (response.status === 416) {
      return new Uint8Array(0);
    }
    // A server that ignores Range answers 200 with the whole file.
    return response.status === 200 ? response.bytes.subarray(offset, offset + length) : response.bytes;
  },

  // Optional, all four or none: an upload session. Nothing may appear under `path` before
  // commitWrite, and abortWrite must throw the staged data away.
  openWrite: async function (path, options) {
    var response = await request("POST", "/uploads", { json: { path: path, overwrite: options.overwrite } });
    return response.json().id;
  },
  writeChunk: async function (id, bytes, offset) {
    await request("PUT", "/uploads/" + query(id) + "?offset=" + offset, { bytes: bytes });
  },
  commitWrite: async function (id) {
    await request("POST", "/uploads/" + query(id) + "/commit");
  },
  abortWrite: async function (id) {
    await request("DELETE", "/uploads/" + query(id), { allow: [404] });
  },

  // Optional.
  makeDirectory: async function (path) {
    await request("POST", "/folders", { json: { path: path } });
  },
  move: async function (from, to) {
    await request("POST", "/move", { json: { from: from, to: to } });
  },
  // Permanent: DualPane asks the user before calling it, and never uses it for "Move to Trash".
  delete: async function (path, recursive) {
    await request("POST", "/delete", { json: { path: path, recursive: recursive } });
  }
});
