'use strict';
// 過濾 `dump-userdef-metadata` 之輸出：DOTF 相關偏好一律不進入配置助手（見 tools/dotf-exclusions.js）。
// 輸出格式與 Foundation JSONSerialization（prettyPrinted ＋ sortedKeys）一致，以免無謂漂移。
// 用法：osascript -l JavaScript tools/host/run.js tools/filter-metadata.js <path-to-json>

const fs = require('node:fs');
const exclusions = require('./dotf-exclusions.js');

function escapeString(value) {
  return JSON.stringify(value).replace(/\//g, '\\/');
}

function formatNumber(value) {
  if (Number.isInteger(value)) return String(value);
  var text = value.toPrecision(17);
  if (text.indexOf('.') >= 0) text = text.replace(/0+$/, '').replace(/\.$/, '');
  return text;
}

function serialize(value, indent) {
  if (value === null) return 'null';
  if (typeof value === 'string') return escapeString(value);
  if (typeof value === 'number') return formatNumber(value);
  if (typeof value === 'boolean') return String(value);
  var childIndent = indent + '  ';
  if (Array.isArray(value)) {
    if (value.length === 0) return '[\n\n' + indent + ']';
    var items = [];
    for (var i = 0; i < value.length; i += 1) {
      items.push(childIndent + serialize(value[i], childIndent));
    }
    return '[\n' + items.join(',\n') + '\n' + indent + ']';
  }
  var keys = Object.keys(value).sort();
  if (keys.length === 0) return '{\n\n' + indent + '}';
  var rows = [];
  for (var j = 0; j < keys.length; j += 1) {
    var key = keys[j];
    rows.push(childIndent + escapeString(key) + ' : ' + serialize(value[key], childIndent));
  }
  return '{\n' + rows.join(',\n') + '\n' + indent + '}';
}

function main() {
  var path = process.argv[2];
  if (!path) throw new Error('用法：tools/host/run.js tools/filter-metadata.js <path-to-json>');
  var root = JSON.parse(fs.readFileSync(path, 'utf8'));
  root.entries = root.entries.filter(function (entry) {
    return !exclusions.isDOTFExcludedKey(entry.key);
  });
  root.count = root.entries.length;
  root.pendingMetadataKeys = (root.pendingMetadataKeys || []).filter(function (key) {
    return !exclusions.isDOTFExcludedKey(key);
  });
  root.missingI18nKeys = (root.missingI18nKeys || []).filter(function (item) {
    for (var i = 0; i < exclusions.DOTF_EXCLUDED_CASE_KEYS.length; i += 1) {
      var prefix = 'i18n:UserDef.' + exclusions.DOTF_EXCLUDED_CASE_KEYS[i];
      if (String(item.key || '').indexOf(prefix) === 0) return false;
    }
    return true;
  });
  fs.writeFileSync(path, serialize(root, '') + '\n');
}

main();
