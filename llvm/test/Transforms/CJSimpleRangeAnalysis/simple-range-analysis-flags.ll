; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.
;
; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-simple-range-analysis -S < %s | FileCheck %s
; RUN: opt -passes='cj-simple-range-analysis,instcombine' -S < %s | FileCheck %s --check-prefix=COMBINED

; Both operations have nsw, but x = -128 is still well-defined: the first
; addition produces -28 and the second produces 72 without wrapping. The folded
; addition by -56 wraps, so it must not inherit nsw and let instcombine fold the
; result to false.
; CHECK-LABEL: @do_not_inherit_nsw(
; COMBINED-LABEL: @do_not_inherit_nsw(
; COMBINED-NEXT: %c = icmp slt i8 %x, -72
; COMBINED-NEXT: ret i1 %c
; CHECK: %[[NSW_SUM:[0-9]+]] = add i8 %x, -56
; CHECK-NEXT: %c = icmp sgt i8 %[[NSW_SUM]], %x
; CHECK-NEXT: ret i1 %c
define i1 @do_not_inherit_nsw(i8 %x) {
  %a = add nsw i8 %x, 100
  %b = add nsw i8 %a, 100
  %c = icmp sgt i8 %b, %x
  ret i1 %c
}

; The outer nuw only constrains the second addition. At x = 2^64 - 2000000000
; the first addition wraps to 0 and the second one does not wrap, so the
; original program stays well defined; the folded addition by 4000000000 wraps,
; so the new operation must not inherit nuw either.
; CHECK-LABEL: @do_not_inherit_nuw(
; COMBINED-LABEL: @do_not_inherit_nuw(
; COMBINED-NEXT: %c = icmp ugt i64 %x, -4000000001
; COMBINED-NEXT: ret i1 %c
; CHECK: %[[NUW_SUM:[0-9]+]] = add i64 %x, 4000000000
; CHECK-NEXT: %c = icmp ult i64 %[[NUW_SUM]], 4000000000
; CHECK-NEXT: ret i1 %c
define i1 @do_not_inherit_nuw(i64 %x) {
  %a = add i64 %x, 2000000000
  %b = add nuw i64 %a, 2000000000
  %c = icmp ult i64 %b, 4000000000
  ret i1 %c
}

; The 64-bit accumulated offset is positive, but truncating it to i32 produces
; a negative constant. That signedness test must not be used to retain nuw.
; CHECK-LABEL: @narrow_sum_drops_nuw(
; COMBINED-LABEL: @narrow_sum_drops_nuw(
; COMBINED-NEXT: %c = icmp ugt i32 %x, 294967295
; COMBINED-NEXT: ret i1 %c
; CHECK: %[[NARROW_SUM:[0-9]+]] = add i32 %x, -294967296
; CHECK-NEXT: %c = icmp ult i32 %[[NARROW_SUM]], -294967296
; CHECK-NEXT: ret i1 %c
define i1 @narrow_sum_drops_nuw(i32 %x) {
  %a = add i32 %x, 2000000000
  %b = add nuw i32 %a, 2000000000
  %c = icmp ult i32 %b, 4000000000
  ret i1 %c
}

; A single add with an unchanged LHS is not reassociated, so its own nuw must
; be preserved even when the constant is negative. InstCombine can then validly
; fold the result to -1.
; CHECK-LABEL: @single_add_nuw_negative(
; COMBINED-LABEL: @single_add_nuw_negative(
; COMBINED-NEXT: ret i64 -1
; CHECK: %[[NEG_SUM:[0-9]+]] = add nuw i64 %x, -1
; CHECK-NEXT: ret i64 %[[NEG_SUM]]
define i64 @single_add_nuw_negative(i64 %x) {
  %a = add nuw i64 %x, -1
  ret i64 %a
}
