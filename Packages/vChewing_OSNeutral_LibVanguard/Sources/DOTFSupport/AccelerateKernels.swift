// (c) 2026 and onwards The vChewing Project (LGPL v3.0 License or later).
// ====================
// This code is released under the SPDX-License-Identifier: `LGPL-3.0-or-later`.

import Foundation

#if canImport(Accelerate)
  import Accelerate

  /// BLAS / vForce wrappers shared by the model decoders when Accelerate is available.
  /// Row-major matrices; the scalar reference implementations remain the fallback on
  /// platforms where Accelerate cannot be imported.
  enum ModelAccel {
    static func fillBias(_ rows: Int, _ cols: Int, bias: [Float], into buffer: inout [Float]) {
      guard rows > 0, cols > 0 else { return }
      bias.withUnsafeBufferPointer { biasBuffer in
        guard let biasBase = biasBuffer.baseAddress else { return }
        buffer.withUnsafeMutableBufferPointer { bufferPtr in
          guard let base = bufferPtr.baseAddress else { return }
          for row in 0 ..< rows {
            memcpy(base.advanced(by: row * cols), biasBase, cols * MemoryLayout<Float>.size)
          }
        }
      }
    }

    /// C = op(A) * op(B) + beta * C for row-major Float matrices.
    static func sgemm(
      rows: Int,
      cols: Int,
      inner: Int,
      a: UnsafePointer<Float>,
      lda: Int,
      b: UnsafePointer<Float>,
      ldb: Int,
      beta: Float,
      c: UnsafeMutablePointer<Float>,
      ldc: Int,
      transB: Bool = false
    ) {
      guard rows > 0, cols > 0, inner > 0 else { return }
      cblas_sgemm(
        CblasRowMajor,
        CblasNoTrans,
        transB ? CblasTrans : CblasNoTrans,
        Int32(rows),
        Int32(cols),
        Int32(inner),
        1.0,
        a,
        Int32(lda),
        b,
        Int32(ldb),
        beta,
        c,
        Int32(ldc)
      )
    }

    /// C = A * B for row-major Double matrices (used by DOTF's output projection).
    static func dgemm(
      rows: Int,
      cols: Int,
      inner: Int,
      a: UnsafePointer<Double>,
      lda: Int,
      b: UnsafePointer<Double>,
      ldb: Int,
      c: UnsafeMutablePointer<Double>,
      ldc: Int
    ) {
      guard rows > 0, cols > 0, inner > 0 else { return }
      cblas_dgemm(
        CblasRowMajor,
        CblasNoTrans,
        CblasNoTrans,
        Int32(rows),
        Int32(cols),
        Int32(inner),
        1.0,
        a,
        Int32(lda),
        b,
        Int32(ldb),
        0.0,
        c,
        Int32(ldc)
      )
    }

    /// Applies the tanh-approximated GELU in place; `scratch` must hold `count` Floats.
    static func geluInPlace(
      _ buffer: UnsafeMutablePointer<Float>,
      scratch: UnsafeMutablePointer<Float>,
      count: Int
    ) {
      guard count > 0 else { return }
      let length = vDSP_Length(count)
      var n = Int32(count)
      var coeff = Float(0.044715)
      var scale = Float(0.7978845608028654)
      var half = Float(0.5)
      var one = Float(1.0)
      vDSP_vsq(buffer, 1, scratch, 1, length)
      vDSP_vmul(scratch, 1, buffer, 1, scratch, 1, length)
      vDSP_vsma(scratch, 1, &coeff, buffer, 1, scratch, 1, length)
      vDSP_vsmul(scratch, 1, &scale, scratch, 1, length)
      vvtanhf(scratch, scratch, &n)
      vDSP_vsadd(scratch, 1, &one, scratch, 1, length)
      vDSP_vmul(buffer, 1, scratch, 1, buffer, 1, length)
      vDSP_vsmul(buffer, 1, &half, buffer, 1, length)
    }

    /// Returns log10 P(target) for one Float logits row; `scratch` must hold `count` Floats.
    static func logProb10(
      row: UnsafePointer<Float>,
      count: Int,
      target: Int,
      scratch: UnsafeMutablePointer<Float>,
      ln10: Double
    )
      -> Double {
      guard count > 0, target >= 0, target < count else { return 0 }
      let length = vDSP_Length(count)
      var n = Int32(count)
      var maxLogit: Float = 0
      vDSP_maxv(row, 1, &maxLogit, length)
      var negMax = -maxLogit
      vDSP_vsadd(row, 1, &negMax, scratch, 1, length)
      vvexpf(scratch, scratch, &n)
      var sum: Float = 0
      vDSP_sve(scratch, 1, &sum, length)
      return (Double(row[target]) - Double(maxLogit) - log(Double(sum))) / ln10
    }

    /// Returns log(sum(exp(row))) for one Float logits row; `scratch` must hold `count` Floats.
    static func logSumExp(
      row: UnsafePointer<Float>,
      count: Int,
      scratch: UnsafeMutablePointer<Float>
    )
      -> Double {
      guard count > 0 else { return 0 }
      let length = vDSP_Length(count)
      var n = Int32(count)
      var maxLogit: Float = 0
      vDSP_maxv(row, 1, &maxLogit, length)
      var negMax = -maxLogit
      vDSP_vsadd(row, 1, &negMax, scratch, 1, length)
      vvexpf(scratch, scratch, &n)
      var sum: Float = 0
      vDSP_sve(scratch, 1, &sum, length)
      return Double(maxLogit) + log(Double(sum))
    }

    /// Returns log10 P(target) for one Double logits row; `scratch` must hold `count` Doubles.
    static func logProb10(
      row: UnsafePointer<Double>,
      count: Int,
      target: Int,
      scratch: UnsafeMutablePointer<Double>,
      ln10: Double
    )
      -> Double {
      guard count > 0, target >= 0, target < count else { return 0 }
      let length = vDSP_Length(count)
      var n = Int32(count)
      var maxLogit: Double = 0
      vDSP_maxvD(row, 1, &maxLogit, length)
      var negMax = -maxLogit
      vDSP_vsaddD(row, 1, &negMax, scratch, 1, length)
      vvexp(scratch, scratch, &n)
      var sum: Double = 0
      vDSP_sveD(scratch, 1, &sum, length)
      return (row[target] - maxLogit - log(sum)) / ln10
    }
  }
#endif
