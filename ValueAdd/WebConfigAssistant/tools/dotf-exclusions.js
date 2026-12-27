'use strict';
// DOTF（組句重排模型）相關偏好一律不進入配置助手：助手不問、不匯出、也不納入曝露面與後設資料；
// 使用者請自行至唯音偏好設定 →「DOTF 設定」頁面調整。此清單為唯一排除真源。
const DOTF_EXCLUDED_CASE_KEYS = [
  'kUseExternalReranker',
  'kExternalRerankerEffectivenessRate',
  'kExternalRerankerChineseModeBehavior',
  'kExternalRerankerManifestPath',
  'kExternalRerankerDisabledClients',
];
const DOTF_EXCLUDED_RAW_VALUES = DOTF_EXCLUDED_CASE_KEYS.map(function (key) {
  return key.slice(1);
});
function isDOTFExcludedKey(key) { return DOTF_EXCLUDED_CASE_KEYS.indexOf(key) >= 0; }
function isDOTFExcludedRawValue(raw) { return DOTF_EXCLUDED_RAW_VALUES.indexOf(raw) >= 0; }
module.exports = {
  DOTF_EXCLUDED_CASE_KEYS: DOTF_EXCLUDED_CASE_KEYS,
  DOTF_EXCLUDED_RAW_VALUES: DOTF_EXCLUDED_RAW_VALUES,
  isDOTFExcludedKey: isDOTFExcludedKey,
  isDOTFExcludedRawValue: isDOTFExcludedRawValue,
};
