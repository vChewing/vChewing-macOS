// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

// MARK: - LingxiSeqInputs

struct LingxiSeqInputs {
  var L: Int = 0
  var P: Int = 0
  var R: Int = 0
  var N: Int = 0
  var branches: Int = 0
  var candidates: Int = 0
  var ids: [Int64] = []
  var bases: [Int64] = []
  var tones: [Int64] = []
  var types: [Int64] = []
  var positions: [Int64] = []
  var mask: [Bool] = []
  var projPos: [Int64] = []
  var targetNode: [Int64] = []
  var targetIDs: [Int64] = []
}

// MARK: - LingxiSeqPolicy

struct LingxiSeqPolicy {
  var textMode: Bool
  var neutralExpand: Bool
  var neutralTolerant: Set<String>
  var neutralBases: Set<String>
}

func lingxiNewSeqPolicy(_ manifest: LingxiSequenceManifest) -> LingxiSeqPolicy {
  var tolerant = Set<String>()
  var bases = Set<String>()
  for reading in manifest.neutralTolerantLast {
    tolerant.insert(reading)
    bases.insert(lingxiStripTone(reading))
  }
  return LingxiSeqPolicy(
    textMode: manifest.textWeight > 0,
    neutralExpand: manifest.neutralExpandPenalty > 0,
    neutralTolerant: tolerant,
    neutralBases: bases
  )
}

private func lingxiKey(_ ids: [Int64], _ count: Int) -> String {
  var result = ""
  for index in 0 ..< count {
    result += "\(ids[index]),"
  }
  return result
}

func lingxiPrepareSeq(
  vocab: LingxiVocab,
  manifest: LingxiSequenceManifest,
  policy: LingxiSeqPolicy,
  context: String,
  reading: [String],
  candidates: [String]
) throws
  -> LingxiSeqInputs {
  if candidates.isEmpty || candidates.count > manifest.limits.maxCandidates {
    throw makeError("unsupported_shape: candidates")
  }
  let n = reading.count
  let textOnly = n == 1
  if textOnly, !policy.textMode || context.isEmpty {
    if !policy.textMode {
      throw makeError("unsupported_mode")
    }
    throw makeError("invalid_context")
  }
  if !textOnly {
    if n < 2 || n > manifest.limits.maxSyllables || n > lingxiMaxSyllables ||
      n < manifest.limits.minSyllables {
      throw makeError("unsupported_shape")
    }
  }
  var seen = Set<String>()
  for candidate in candidates {
    if seen.contains(candidate) {
      throw makeError("duplicate_candidates")
    }
    seen.insert(candidate)
  }
  var encoded: [[Int64]] = []
  encoded.reserveCapacity(candidates.count)
  for candidate in candidates {
    let text = Array(candidate.unicodeScalars)
    if text.count != n {
      throw makeError("candidate_alignment_or_score")
    }
    var ids: [Int64] = []
    ids.reserveCapacity(n)
    for scalar in text {
      guard let id = vocab.chars[scalar] else {
        throw makeError("unknown_character")
      }
      ids.append(id)
    }
    encoded.append(ids)
  }

  var sounds: [LingxiSound] = []
  var neutral = false
  if !textOnly {
    for entry in reading {
      sounds.append(try vocab.syllable(entry))
    }
    let lastText = reading[n - 1]
    if policy.neutralExpand {
      let scalars = Array(lastText.unicodeScalars)
      neutral = !scalars.isEmpty && scalars[scalars.count - 1] != lingxiLeadingDot
        && policy.neutralBases.contains(lingxiStripTone(lastText))
    } else {
      neutral = policy.neutralTolerant.contains(lastText)
    }
  }

  var branches: [[LingxiSound]] = []
  if textOnly {
    branches = [[LingxiSound(base: 0, tone: 0)]]
  } else {
    let last = sounds[n - 1]
    branches = [[last, LingxiSound(base: 0, tone: 0)]]
    if neutral {
      branches.append([
        LingxiSound(base: last.base, tone: 5),
        LingxiSound(base: 0, tone: 0),
      ])
    }
  }

  var contextScalars = Array(context.unicodeScalars)
  if contextScalars.count > manifest.limits.contextRunes {
    contextScalars = Array(contextScalars.suffix(manifest.limits.contextRunes))
  }

  var ids: [Int64] = [lingxiTokenBOS]
  for scalar in contextScalars {
    ids.append(vocab.char(scalar))
  }
  ids.append(lingxiTokenSEP)
  let head = ids.count
  var bases = [Int64](repeating: 0, count: head)
  var tones = [Int64](repeating: 0, count: head)
  var types = [Int64](repeating: 0, count: head)
  if !textOnly {
    for sound in sounds[0 ..< (n - 1)] {
      ids.append(lingxiTokenPad)
      bases.append(sound.base)
      tones.append(sound.tone)
      types.append(1)
    }
  }
  let S = ids.count
  var positions: [Int64] = []
  positions.reserveCapacity(S)
  for index in 0 ..< S {
    positions.append(Int64(index))
  }
  var parent: [Int: Int] = [:]

  func push(
    _ id: Int64, _ base: Int64, _ tone: Int64, _ kind: Int64, _ pos: Int64
  )
    -> Int {
    ids.append(id)
    bases.append(base)
    tones.append(tone)
    types.append(kind)
    positions.append(pos)
    return ids.count - 1
  }

  var nodes: [[String: Int]] = Array(repeating: [:], count: branches.count)
  for (bi, branch) in branches.enumerated() {
    var prev = -1
    for (k, sound) in branch.enumerated() {
      var id = lingxiTokenPad
      var kind: Int64 = 1
      if k == branch.count - 1 {
        id = lingxiTokenOUT
        kind = 0
      }
      let at = push(id, sound.base, sound.tone, kind, Int64(S + k))
      if prev >= 0 {
        parent[at] = prev
      }
      prev = at
    }
    let P = S + branch.count
    var node: [String: Int] = ["": prev]
    for candidate in encoded {
      if n > 1 {
        for i in 1 ..< n {
          let key = lingxiKey(candidate, i)
          if node[key] != nil {
            continue
          }
          let at = push(candidate[i - 1], 0, 0, 2, Int64(P + i - 1))
          parent[at] = node[lingxiKey(candidate, i - 1)]!
          node[key] = at
        }
      }
    }
    nodes[bi] = node
  }

  let L = ids.count
  var mask = [Bool](repeating: false, count: L * L)
  for q in 0 ..< S {
    for k in 0 ... q {
      mask[q * L + k] = true
    }
  }
  for q in S ..< L {
    for k in 0 ..< S {
      mask[q * L + k] = true
    }
    var a = q
    while true {
      mask[q * L + a] = true
      guard let par = parent[a] else {
        break
      }
      a = par
    }
  }

  var projSet = Set<Int>()
  for node in nodes {
    for value in node.values {
      projSet.insert(value)
    }
  }
  let proj = projSet.sorted()
  var index: [Int: Int64] = [:]
  index.reserveCapacity(proj.count)
  var projPos: [Int64] = []
  projPos.reserveCapacity(proj.count)
  for (i, x) in proj.enumerated() {
    index[x] = Int64(i)
    projPos.append(Int64(x))
  }
  let P = proj.count

  var targetNode: [Int64] = []
  var targetIDs: [Int64] = []
  targetNode.reserveCapacity(branches.count * encoded.count * n)
  targetIDs.reserveCapacity(branches.count * encoded.count * n)
  for bi in 0 ..< nodes.count {
    for candidate in encoded {
      for i in 0 ..< n {
        targetNode.append(index[nodes[bi][lingxiKey(candidate, i)]!]!)
        targetIDs.append(candidate[i] - lingxiTargetOffset)
      }
    }
  }

  return LingxiSeqInputs(
    L: L,
    P: P,
    R: branches.count * encoded.count,
    N: n,
    branches: branches.count,
    candidates: encoded.count,
    ids: ids,
    bases: bases,
    tones: tones,
    types: types,
    positions: positions,
    mask: mask,
    projPos: projPos,
    targetNode: targetNode,
    targetIDs: targetIDs
  )
}

func lingxiFold(_ raw: [Double], candidates: Int, rows: Int) throws -> [Double] {
  guard raw.count == rows else {
    throw makeError("nonfinite_neural_score")
  }
  var out = [Double](repeating: -1e300, count: candidates)
  for (row, value) in raw.enumerated() {
    guard value.isFinite else {
      throw makeError("nonfinite_neural_score")
    }
    let c = row % candidates
    if value > out[c] {
      out[c] = value
    }
  }
  return out
}
