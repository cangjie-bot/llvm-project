; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -passes=cj-simple-opt -S < %s | FileCheck %s

; A dominating successor block does not prove that the origin was entered
; through the selected edge.
; CHECK-LABEL: @block_not_edge(
; CHECK: br i1 %later, label %then, label %exit
define i1 @block_not_edge(i64 %limit) {
entry:
  %smaller = sub nuw i64 %limit, 1
  %earlier = icmp uge i64 3, %smaller
  br i1 %earlier, label %alternate, label %body

alternate:
  br label %body

body:
  %later = icmp ult i64 3, %limit
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; Both successors being the same block does not prove which condition edge
; was selected.
; CHECK-LABEL: @same_successor(
; CHECK: br i1 %later, label %then, label %exit
define i1 @same_successor(i64 %limit) {
entry:
  %earlier = icmp ult i64 3, %limit
  br i1 %earlier, label %body, label %body

body:
  %larger = add nuw i64 %limit, 1
  %later = icmp ult i64 3, %larger
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; For an empty array, "size - 1" wraps to UINT64_MAX. Without nuw it cannot be
; treated as a smaller upper bound.
; CHECK-LABEL: @sub_without_nuw(
; CHECK: br i1 %later, label %then, label %exit
define i1 @sub_without_nuw(i64 %limit) {
entry:
  %smaller = sub i64 %limit, 1
  %earlier = icmp ult i64 3, %smaller
  br i1 %earlier, label %body, label %exit

body:
  %later = icmp ult i64 3, %limit
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; With nuw, "size - 1" cannot wrap, so the smaller bound proves the later one.
; CHECK-LABEL: @sub_with_nuw(
; CHECK: br i1 true, label %then, label %exit
define i1 @sub_with_nuw(i64 %limit) {
entry:
  %smaller = sub nuw i64 %limit, 1
  %earlier = icmp ult i64 3, %smaller
  br i1 %earlier, label %body, label %exit

body:
  %later = icmp ult i64 3, %limit
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; "V | C" is not strictly larger than V, so a strict comparison cannot use it.
; CHECK-LABEL: @or_not_strict(
; CHECK: %larger = or i64 %limit, 1
; CHECK: br i1 %later, label %then, label %exit
define i1 @or_not_strict(i64 %limit) {
entry:
  %earlier = icmp ule i64 3, %limit
  br i1 %earlier, label %body, label %exit

body:
  %larger = or i64 %limit, 1
  %later = icmp ult i64 3, %larger
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; Adding the all-ones constant with nuw decreases the unsigned operand.
; CHECK-LABEL: @add_high_bit(
; CHECK: br i1 %later, label %then, label %exit
define i1 @add_high_bit(i64 %limit) {
entry:
  %sum = add nuw i64 %limit, -1
  %earlier = icmp ult i64 3, %sum
  br i1 %earlier, label %body, label %exit
body:
  %later = icmp ult i64 3, %limit
  br i1 %later, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A non-wrapping increase preserves the earlier strict bound.
; CHECK-LABEL: @positive_add(
; CHECK: br i1 true, label %then, label %exit
define i1 @positive_add(i64 %limit) {
entry:
  %earlier = icmp ult i64 3, %limit
  br i1 %earlier, label %body, label %exit

body:
  %larger = add nuw i64 %limit, 1
  %later = icmp ult i64 3, %larger
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; A non-wrapping OR preserves the earlier strict bound.
; CHECK-LABEL: @positive_or(
; CHECK: br i1 true, label %then, label %exit
define i1 @positive_or(i64 %limit) {
entry:
  %earlier = icmp uge i64 1, %limit
  br i1 %earlier, label %exit, label %body

body:
  %larger = or i64 %limit, 1
  %later = icmp ult i64 1, %larger
  br i1 %later, label %then, label %exit

then:
  ret i1 true

exit:
  ret i1 false
}

; Subtracting the all-ones constant with nuw decreases the bound.
; CHECK-LABEL: @sub_high_bit(
; CHECK: br i1 %later, label %then, label %exit
define i1 @sub_high_bit(i64 %limit) {
entry:
  %earlier = icmp ult i64 3, %limit
  br i1 %earlier, label %body, label %exit
body:
  %difference = sub nuw i64 %limit, -1
  %later = icmp ult i64 3, %difference
  br i1 %later, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; Model the checked induction variable in std.sort.unstableSort. The overflow
; edge exits the loop, so the index starts at zero and stays nonnegative.
; CHECK-LABEL: @signed_loop_bound(
; CHECK: body:
; CHECK: br i1 true, label %advance, label %exit
define void @signed_loop_bound(i64 %size) {
entry:
  %last = add nsw i64 %size, -1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %advance ]
  %more = icmp slt i64 %i, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i64 %i, %size
  br i1 %in.bounds, label %advance, label %exit
advance:
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %i, i64 1)
  %next = extractvalue { i64, i1 } %sum, 0
  %overflow = extractvalue { i64, i1 } %sum, 1
  br i1 %overflow, label %exit, label %loop
exit:
  ret void
}

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)

; A nuw subtraction gives the same strict upper bound without wrapping.
; CHECK-LABEL: @signed_sub_nuw_bound(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_sub_nuw_bound(i8 %size) {
entry:
  %last = sub nuw i8 %size, 1
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The add nsw relation is recognized with the constant on either operand.
; CHECK-LABEL: @signed_commuted_add_nsw(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_commuted_add_nsw(i8 %size) {
entry:
  %last = add nsw i8 -1, %size
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A reversed signed comparison on its true edge also proves the unsigned bound.
; CHECK-LABEL: @signed_reverse_true_edge(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_reverse_true_edge(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sge i8 %last, 3
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The equivalent reversed comparison uses its false edge.
; CHECK-LABEL: @signed_reverse_false_edge(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_reverse_false_edge(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp slt i8 %last, 3
  br i1 %more, label %exit, label %body
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The false edge of a strict ordered comparison also gives an upper bound.
; CHECK-LABEL: @signed_op0_sge_false(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_op0_sge_false(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sge i8 3, %last
  br i1 %more, label %exit, label %body
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A non-strict true edge uses the strict signed bound relation.
; CHECK-LABEL: @signed_op0_sle_true(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_op0_sle_true(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sle i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The false edge of a non-strict comparison also proves the unsigned bound.
; CHECK-LABEL: @signed_op0_sgt_false(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_op0_sgt_false(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sgt i8 3, %last
  br i1 %more, label %exit, label %body
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The reversed strict comparison uses its true edge.
; CHECK-LABEL: @signed_reverse_sgt_true(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_reverse_sgt_true(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sgt i8 %last, 3
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; The reversed non-strict comparison uses its false edge.
; CHECK-LABEL: @signed_reverse_sle_false(
; CHECK: br i1 true, label %then, label %exit
define i1 @signed_reverse_sle_false(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %more = icmp sle i8 %last, 3
  br i1 %more, label %exit, label %body
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A signed ordering relation cannot be used with an unsigned predicate.
; For size == 0, last is UINT8_MAX while signed last is -1.
; CHECK-LABEL: @signed_unsigned_predicate(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @signed_unsigned_predicate(i8 %size) {
entry:
  %last = add nsw i8 %size, -1
  %not.less = icmp ugt i8 3, %last
  br i1 %not.less, label %exit, label %body
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A positive nsw offset makes the intermediate bound larger than size.
; CHECK-LABEL: @signed_positive_add_nsw(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @signed_positive_add_nsw(i8 %size) {
entry:
  %last = add nsw i8 %size, 1
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A wrapping add cannot establish a narrower upper bound.
; CHECK-LABEL: @signed_add_without_nsw(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @signed_add_without_nsw(i8 %size) {
entry:
  %last = add i8 %size, -1
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A wrapping subtraction cannot establish a narrower upper bound.
; CHECK-LABEL: @signed_sub_without_nuw(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @signed_sub_without_nuw(i8 %size) {
entry:
  %last = sub i8 %size, 1
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; A zero offset does not create a narrower signed bound.
; CHECK-LABEL: @signed_zero_offset(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @signed_zero_offset(i8 %size) {
entry:
  %last = add nsw i8 %size, 0
  %more = icmp slt i8 3, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i8 3, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}
