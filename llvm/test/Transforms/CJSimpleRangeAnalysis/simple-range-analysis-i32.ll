; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.
;
; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-simple-range-analysis -S < %s | FileCheck %s

; Adding one to INT32_MAX produces INT32_MIN, so the negative result
; does not rule out INT32_MAX. Modeling the offset and comparison in 64 bits
; loses that case by using the wrong modulus.
; CHECK-LABEL: @i32_wrap(
; CHECK-NOT: .split
; CHECK: negative:  ; preds = %entry
; CHECK-NEXT: %max = icmp eq i32 %x, 2147483647
; CHECK-NEXT: br i1 %max, label %wrapped, label %other
define i32 @i32_wrap(i32 %x) {
entry:
  %y = add i32 %x, 1
  %neg = icmp slt i32 %y, 0
  br i1 %neg, label %negative, label %other
negative:
  %max = icmp eq i32 %x, 2147483647
  br i1 %max, label %wrapped, label %other
wrapped:
  ret i32 1
other:
  ret i32 0
}

; Reduced from a safe Cangjie array access. For x in [101, 126], the old
; 64-bit model concludes that x + 10 is non-negative and bypasses oob.
; At x == 120 the i8 addition wraps to -126, so the oob branch is reachable.
; CHECK-LABEL: @i8_bounds_check(
; CHECK-NOT: .split
; CHECK: check:
; CHECK-NEXT: %[[Y:.*]] = add nuw i8 %x, 10
; CHECK-NEXT: %[[OOB:.*]] = icmp slt i8 %[[Y]], 0
; CHECK-NEXT: br i1 %[[OOB]], label %oob, label %load
define i64 @i8_bounds_check(i8 %x) {
entry:
  %offset = add i8 %x, -101
  %in.range = icmp ult i8 %offset, 26
  br i1 %in.range, label %check, label %exit
check:
  %y = add nuw i8 %x, 10
  %is.oob = icmp slt i8 %y, 0
  br i1 %is.oob, label %oob, label %load
load:
  %index = sext i8 %y to i64
  ret i64 %index
oob:
  ret i64 -2
exit:
  ret i64 -1
}

; The intersection cached at %middle is [4, 8). Only the cached upper
; bound proves that the final comparison is true.
; CHECK-LABEL: @i32_cached_range(
; CHECK: last.split:
; CHECK-NEXT: br label %yes
define i32 @i32_cached_range(i32 %x) {
entry:
  %small = icmp ult i32 %x, 8
  br i1 %small, label %middle, label %no
middle:
  %large = icmp uge i32 %x, 4
  br i1 %large, label %last, label %no
last:
  %check = icmp ult i32 %x, 8
  br i1 %check, label %yes, label %no
yes:
  ret i32 1
no:
  ret i32 0
}

; Signed 64-bit wrapping: INT64_MAX + 10 wraps negative, so x > 100 does not
; imply x + 10 > 105. Relocating the constant to 95 would fold the branch.
; CHECK-LABEL: @i64_wrap(
; CHECK-NOT: .split
; CHECK: check:  ; preds = %entry
; CHECK-NEXT: %[[Y:.*]] = add i64 %x, 10
; CHECK-NEXT: %[[CMP:.*]] = icmp sgt i64 %[[Y]], 105
; CHECK-NEXT: br i1 %[[CMP]], label %take, label %skip
define i64 @i64_wrap(i64 %x) {
entry:
  %guard = icmp sgt i64 %x, 100
  br i1 %guard, label %check, label %skip
check:
  %y = add i64 %x, 10
  %c = icmp sgt i64 %y, 105
  br i1 %c, label %take, label %skip
take:
  ret i64 1
skip:
  ret i64 0
}
