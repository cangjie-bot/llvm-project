; RUN: opt -passes=cj-simple-opt -S < %s | FileCheck %s

%ArrayLayout.i64 = type { i64, [0 x i64] }

; A negative array element can pass the signed comparison but must fail
; the unsigned bounds check.
define i1 @array_element_index(%ArrayLayout.i64 addrspace(1)* %indices, i64 %size) gc "cangjie" {
; CHECK-LABEL: define i1 @array_element_index(
; CHECK:       %in.bounds = icmp ult i64 %idx, %size
; CHECK-NEXT:  br i1 %in.bounds, label %ok, label %fail
entry:
  %ptr = getelementptr %ArrayLayout.i64, %ArrayLayout.i64 addrspace(1)* %indices, i64 0, i32 1, i64 0
  %idx = load i64, i64 addrspace(1)* %ptr
  %limit = sub i64 %size, 1
  %below = icmp slt i64 %idx, %limit
  br i1 %below, label %check, label %fail

check:
  %in.bounds = icmp ult i64 %idx, %size
  br i1 %in.bounds, label %ok, label %fail

ok:
  ret i1 true

fail:
  ret i1 false
}
