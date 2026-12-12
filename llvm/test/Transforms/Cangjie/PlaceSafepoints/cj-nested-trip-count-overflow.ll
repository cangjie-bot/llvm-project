; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt < %s -passes=place-safepoints --cangjie-pipeline -S | FileCheck %s

; mustBeCJFiniteCountedLoop multiplies the outer backedge count by the subloop
; count to decide whether the whole nest is a short counted loop.  The product
; has to be computed with overflow detection: 2^48 * 2^16 wraps to 0 in a
; 64-bit multiply, which made such a nest look finite and dropped the backedge
; poll, so the thread could not reach a safepoint while GC stops the world.
; Both multiplications in that function are covered: the second one is reached
; when the first one already reported an overflow.
; https://gitcode.com/Cangjie/llvm-project/issues/241

@g = global i64 0

; 2^48 * 2^16 == 2^64, wraps to 0.
; CHECK-LABEL: @nested_2_48_2_16(
; CHECK: call void @do_safepoint()
; CHECK: outer.latch:
; CHECK: call void @do_safepoint()
define void @nested_2_48_2_16() gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %v = load volatile i64, i64* @g
  %x = xor i64 %v, %j
  store volatile i64 %x, i64* @g
  %j.next = add nuw i64 %j, 1
  %jc = icmp ult i64 %j, 65536
  br i1 %jc, label %inner, label %outer.latch

outer.latch:
  %i.next = add nuw i64 %i, 1
  %ic = icmp ult i64 %i, 281474976710656
  br i1 %ic, label %outer, label %exit

exit:
  ret void
}

; 2^63 * 2 == 2^64, wraps to 0.
; CHECK-LABEL: @nested_2_63_2(
; CHECK: call void @do_safepoint()
; CHECK: outer.latch:
; CHECK: call void @do_safepoint()
define void @nested_2_63_2() gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %v = load volatile i64, i64* @g
  %x = xor i64 %v, %j
  store volatile i64 %x, i64* @g
  %j.next = add nuw i64 %j, 1
  %jc = icmp ult i64 %j, 2
  br i1 %jc, label %inner, label %outer.latch

outer.latch:
  %i.next = add nuw i64 %i, 1
  %ic = icmp ult i64 %i, 9223372036854775808
  br i1 %ic, label %outer, label %exit

exit:
  ret void
}

; Control: (2^48 - 1) * 2^16 does not wrap, so the nest is still not finite
; and the poll is kept as before.
; CHECK-LABEL: @nested_no_overflow(
; CHECK: outer.latch:
; CHECK: call void @do_safepoint()
define void @nested_no_overflow() gc "cangjie" {
entry:
  br label %outer

outer:
  %i = phi i64 [ 0, %entry ], [ %i.next, %outer.latch ]
  br label %inner

inner:
  %j = phi i64 [ 0, %outer ], [ %j.next, %inner ]
  %v = load volatile i64, i64* @g
  %x = xor i64 %v, %j
  store volatile i64 %x, i64* @g
  %j.next = add nuw i64 %j, 1
  %jc = icmp ult i64 %j, 65536
  br i1 %jc, label %inner, label %outer.latch

outer.latch:
  %i.next = add nuw i64 %i, 1
  %ic = icmp ult i64 %i, 281474976710655
  br i1 %ic, label %outer, label %exit

exit:
  ret void
}

; This function is inlined when inserting a poll.
declare void @do_safepoint()

define void @gc.safepoint_poll() {
entry:
  call void @do_safepoint()
  ret void
}
