; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt < %s -passes=place-safepoints --cangjie-pipeline -S | FileCheck %s

; mustBeCJFiniteCountedLoop multiplies the outer backedge count by the subloop
; count to decide whether the whole nest is a short counted loop.  The product
; has to be computed with overflow detection: a plain 64-bit multiply wraps
; around, so a nest that is effectively endless can pass for a short counted
; loop and lose its backedge poll, and the thread running it can never reach a
; safepoint while GC stops the world.
; https://gitcode.com/Cangjie/llvm-project/issues/241

; Every loop in the nest below has a single exit, the latch itself, so SCEV
; bounds the outer backedge count exactly.  Both multiplications are reached
; here: the one fed by getConstantMaxBackedgeTakenCount overflows, and the one
; fed by getExitCount is then tried with the same count and overflows too, so
; leaving either of them without overflow detection fails this test.  A nest
; that carries an extra exit SCEV cannot count is covered by
; cj-nested-trip-count-overflow.ll.

; The IR is what cjc emits for the following Cangjie program, compiled with
;   cjc v.cj -O2 --int-overflow=wrapping
; and captured right before place-safepoints runs
; (opt -O2 --cangjie-pipeline -S -print-before=place-safepoints):
;
;   var g: Int64 = 0
;
;   func nested(): Unit {
;       var i: Int64 = 0
;       while (i < 9218866237129883393) {
;           var j: Int64 = 0
;           while (j < 65536) {
;               g = g * 3 + j
;               j = j + 1
;           }
;           i = i + 1
;       }
;   }
;
;   main(): Int64 {
;       nested()
;       return g
;   }
;
; Wrapping arithmetic keeps the overflow checks out of the loop bodies, and the
; store to a global keeps the loops from being folded into closed forms; without
; either the nest grows extra exits or disappears.
;
; The inner body is unrolled 32 times, so the inner loop takes 2048 iterations
; and its backedge count is 2047.  The outer backedge count is
; 9218866237129883392, and 9218866237129883392 * 2047 mod 2^64 is 256, which
; fits in the 32-bit counted loop width.  Before the fix the outer backedge
; (bb6) got no poll at all.
;
; Only the functions that have nothing to do with the loop nest were dropped,
; together with the debug info; the loop nest itself is untouched.

; The outer latch is the only place that compares against the outer bound, so
; anchoring on that comparison is enough to pin the poll to the outer backedge.
; CHECK-LABEL: define void @_CN7default6nestedHv(
; CHECK:       icmp eq i64 %{{[0-9]+}}, 9218866237129883393
; CHECK-NEXT:  call cangjiegccc void @CJ_MCC_HandleSafepoint()
; CHECK-NEXT:  br i1

; ModuleID = 'nested_trip_count_overflow_max_backedge'
source_filename = "0-default"
target datalayout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i64:64-f80:128-n8:16:32:64-S128"
target triple = "x86_64-unknown-linux-gnu"

%Unit.Type = type {}

@_CN7default1gE = local_unnamed_addr global i64 0, align 8, !GlobalVarType !0, !ReflectionGV !1 #0

define private i32 @"__cj_personality_v0$"(...) {
entry:
  ret i32 0
}

define void @_CN7default6nestedHv(%Unit.Type* noalias nocapture readnone sret(%Unit.Type) %0) local_unnamed_addr #12 gc "cangjie" personality i32 (...)* @"__cj_personality_v0$" {
allocas:
  %_CN7default1gE.promoted2 = load i64, i64* @_CN7default1gE, align 8
  br label %bb5.preheader

bb5.preheader:                                    ; preds = %bb6, %allocas
  %i.05 = phi i64 [ 0, %allocas ], [ %98, %bb6 ]
  %.lcssa34 = phi i64 [ %_CN7default1gE.promoted2, %allocas ], [ %96, %bb6 ]
  br label %bb7

bb7:                                              ; preds = %bb7, %bb5.preheader
  %j.01 = phi i64 [ 0, %bb5.preheader ], [ %97, %bb7 ]
  %1 = phi i64 [ %.lcssa34, %bb5.preheader ], [ %96, %bb7 ]
  %2 = mul i64 %1, 3
  %3 = add i64 %2, %j.01
  %4 = or i64 %j.01, 1
  %5 = mul i64 %3, 3
  %6 = add i64 %5, %4
  %7 = or i64 %j.01, 2
  %8 = mul i64 %6, 3
  %9 = add i64 %8, %7
  %10 = or i64 %j.01, 3
  %11 = mul i64 %9, 3
  %12 = add i64 %11, %10
  %13 = or i64 %j.01, 4
  %14 = mul i64 %12, 3
  %15 = add i64 %14, %13
  %16 = or i64 %j.01, 5
  %17 = mul i64 %15, 3
  %18 = add i64 %17, %16
  %19 = or i64 %j.01, 6
  %20 = mul i64 %18, 3
  %21 = add i64 %20, %19
  %22 = or i64 %j.01, 7
  %23 = mul i64 %21, 3
  %24 = add i64 %23, %22
  %25 = or i64 %j.01, 8
  %26 = mul i64 %24, 3
  %27 = add i64 %26, %25
  %28 = or i64 %j.01, 9
  %29 = mul i64 %27, 3
  %30 = add i64 %29, %28
  %31 = or i64 %j.01, 10
  %32 = mul i64 %30, 3
  %33 = add i64 %32, %31
  %34 = or i64 %j.01, 11
  %35 = mul i64 %33, 3
  %36 = add i64 %35, %34
  %37 = or i64 %j.01, 12
  %38 = mul i64 %36, 3
  %39 = add i64 %38, %37
  %40 = or i64 %j.01, 13
  %41 = mul i64 %39, 3
  %42 = add i64 %41, %40
  %43 = or i64 %j.01, 14
  %44 = mul i64 %42, 3
  %45 = add i64 %44, %43
  %46 = or i64 %j.01, 15
  %47 = mul i64 %45, 3
  %48 = add i64 %47, %46
  %49 = or i64 %j.01, 16
  %50 = mul i64 %48, 3
  %51 = add i64 %50, %49
  %52 = or i64 %j.01, 17
  %53 = mul i64 %51, 3
  %54 = add i64 %53, %52
  %55 = or i64 %j.01, 18
  %56 = mul i64 %54, 3
  %57 = add i64 %56, %55
  %58 = or i64 %j.01, 19
  %59 = mul i64 %57, 3
  %60 = add i64 %59, %58
  %61 = or i64 %j.01, 20
  %62 = mul i64 %60, 3
  %63 = add i64 %62, %61
  %64 = or i64 %j.01, 21
  %65 = mul i64 %63, 3
  %66 = add i64 %65, %64
  %67 = or i64 %j.01, 22
  %68 = mul i64 %66, 3
  %69 = add i64 %68, %67
  %70 = or i64 %j.01, 23
  %71 = mul i64 %69, 3
  %72 = add i64 %71, %70
  %73 = or i64 %j.01, 24
  %74 = mul i64 %72, 3
  %75 = add i64 %74, %73
  %76 = or i64 %j.01, 25
  %77 = mul i64 %75, 3
  %78 = add i64 %77, %76
  %79 = or i64 %j.01, 26
  %80 = mul i64 %78, 3
  %81 = add i64 %80, %79
  %82 = or i64 %j.01, 27
  %83 = mul i64 %81, 3
  %84 = add i64 %83, %82
  %85 = or i64 %j.01, 28
  %86 = mul i64 %84, 3
  %87 = add i64 %86, %85
  %88 = or i64 %j.01, 29
  %89 = mul i64 %87, 3
  %90 = add i64 %89, %88
  %91 = or i64 %j.01, 30
  %92 = mul i64 %90, 3
  %93 = add i64 %92, %91
  %94 = or i64 %j.01, 31
  %95 = mul i64 %93, 3
  %96 = add i64 %95, %94
  %97 = add nuw nsw i64 %j.01, 32
  %exitcond.not.31 = icmp eq i64 %97, 65536
  br i1 %exitcond.not.31, label %bb6, label %bb7

bb6:                                              ; preds = %bb7
  %98 = add nuw nsw i64 %i.05, 1
  %exitcond6.not = icmp eq i64 %98, 9218866237129883393
  br i1 %exitcond6.not, label %bb3, label %bb5.preheader

bb3:                                              ; preds = %bb6
  store i64 %96, i64* @_CN7default1gE, align 8
  ret void
}

attributes #0 = { "CJGlobalValue" }
attributes #12 = { nofree norecurse nosync nounwind "EscapeAnalysis" }

!functions = !{}
!global_variables = !{!1}

!0 = !{!"l"}
!1 = !{!"g", !"Int64.ti", !"_CN7default1gE", !2}
!2 = !{!"reflectVersion1", !"none"}
