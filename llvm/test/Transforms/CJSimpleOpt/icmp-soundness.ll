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
