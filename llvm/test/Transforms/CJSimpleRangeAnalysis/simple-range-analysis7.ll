; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.
;
; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-simple-range-analysis -S < %s | FileCheck %s

; Issue 245: x == 0 passes the first bounds check but fails the second.
; CHECK-LABEL: @ugt_wrap(
; CHECK: br i1 %guard, label %oob1, label %test{{$}}
; CHECK: test:
; CHECK-NEXT: %[[SUB:.*]] = add nsw i64 %x, -1
; CHECK-NEXT: %check = icmp ugt i64 %[[SUB]], 3
; CHECK-NEXT: br i1 %check, label %oob2, label %ok
define i64 @ugt_wrap(i64 %x) {
  %guard = icmp ugt i64 %x, 3
  br i1 %guard, label %oob1, label %test
test:
  %sub = add nsw i64 %x, -1
  %check = icmp ugt i64 %sub, 3
  br i1 %check, label %oob2, label %ok
oob1: ret i64 -1
oob2: ret i64 -2
ok:   ret i64 %sub
}

; The wrapped input x == 0 reaches test through the true edge.
; CHECK-LABEL: @uge_wrap(
; CHECK: br i1 %guard, label %test, label %exit{{$}}
; CHECK: test:
; CHECK-NEXT: %check = icmp uge i64 %x, 1
; CHECK-NEXT: br i1 %check, label %ok, label %oob
define i64 @uge_wrap(i64 %x) {
  %sub = add i64 %x, -1
  %guard = icmp uge i64 %sub, 8
  br i1 %guard, label %test, label %exit
test:
  %check = icmp uge i64 %x, 1
  br i1 %check, label %ok, label %oob
exit: ret i64 0
oob:  ret i64 -1
ok:   ret i64 %sub
}

; Zero-offset UGT comparisons keep the existing threading optimization.
; CHECK-LABEL: @diff_zero_still_threads(
; CHECK: test.split:
; CHECK-NEXT: br label %yes
define i1 @diff_zero_still_threads(i64 %x) {
  %guard = icmp ugt i64 %x, 3
  br i1 %guard, label %test, label %no
test:
  %check = icmp ugt i64 %x, 2
  br i1 %check, label %yes, label %no
yes: ret i1 true
no:  ret i1 false
}
