; RUN: opt -passes=licm --cangjie-pipeline -S < %s | FileCheck %s
;
; A non-null pointer to an object does not make every GEP into that object
; dereferenceable. In particular, LICM must not speculate an array element load
; above the bounds check that guards it. Reported as llvm-project issue #252.

; The Cangjie-specific proof for a base pointer remains valid.
; CHECK-LABEL: define i64 @base_pointer(
; CHECK: entry:
; CHECK: %value = load i64, i64 addrspace(1)* %base, align 8
; CHECK: br label %loop
define i64 @base_pointer(i64 addrspace(1)** %slot, i64 %n) {
entry:
  %base = load i64 addrspace(1)*, i64 addrspace(1)** %slot, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sum.next, %latch ]
  %cmp = icmp slt i64 %i, %n
  br i1 %cmp, label %body, label %exit
body:
  %guard = icmp eq i64 %n, 0
  br i1 %guard, label %read, label %latch
read:
  %value = load i64, i64 addrspace(1)* %base, align 8
  %sum.read = add i64 %sum, %value
  br label %latch
latch:
  %sum.next = phi i64 [ %sum, %body ], [ %sum.read, %read ]
  %next = add nuw nsw i64 %i, 1
  br label %loop
exit:
  ret i64 %sum
}

; The dynamic offset is only valid when idx is zero. Both the GEP and its load
; are loop-invariant, but only the GEP may be speculated.
; CHECK-LABEL: define i64 @dynamic_gep(
; CHECK: read:
; CHECK: %value = load i64, i64 addrspace(1)* %gep, align 8
define i64 @dynamic_gep(i64 addrspace(1)** %slot, i64 %idx, i64 %n) {
entry:
  %base = load i64 addrspace(1)*, i64 addrspace(1)** %slot, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sum.next, %latch ]
  %cmp = icmp slt i64 %i, %n
  br i1 %cmp, label %body, label %exit
body:
  %guard = icmp eq i64 %idx, 0
  br i1 %guard, label %read, label %latch
read:
  %gep = getelementptr inbounds i64, i64 addrspace(1)* %base, i64 %idx
  %value = load i64, i64 addrspace(1)* %gep, align 8
  %sum.read = add i64 %sum, %value
  br label %latch
latch:
  %sum.next = phi i64 [ %sum, %body ], [ %sum.read, %read ]
  %next = add nuw nsw i64 %i, 1
  br label %loop
exit:
  ret i64 %sum
}

; The temporary issue-specific rule deliberately preserves the existing
; constant-offset optimization.
; CHECK-LABEL: define i64 @constant_gep_unknown_size(
; CHECK: entry:
; CHECK: %value = load i64, i64 addrspace(1)* %gep, align 8
; CHECK: br label %loop
define i64 @constant_gep_unknown_size(i64 addrspace(1)** %slot, i64 %n) {
entry:
  %base = load i64 addrspace(1)*, i64 addrspace(1)** %slot, align 8
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sum.next, %latch ]
  %cmp = icmp slt i64 %i, %n
  br i1 %cmp, label %body, label %exit
body:
  %guard = icmp eq i64 %n, 0
  br i1 %guard, label %read, label %latch
read:
  %gep = getelementptr inbounds i64, i64 addrspace(1)* %base, i64 1
  %value = load i64, i64 addrspace(1)* %gep, align 8
  %sum.read = add i64 %sum, %value
  br label %latch
latch:
  %sum.next = phi i64 [ %sum, %body ], [ %sum.read, %read ]
  %next = add nuw nsw i64 %i, 1
  br label %loop
exit:
  ret i64 %sum
}

; Generic object-size reasoning still handles a known, in-bounds stack offset.
; The array has 2 elements, so element 1 is a non-zero in-bounds offset.
; CHECK-LABEL: define i64 @constant_gep_alloca(
; CHECK: entry:
; CHECK: %value = load i64, i64* %gep, align 8
; CHECK: br label %loop
define i64 @constant_gep_alloca(i64 %n) {
entry:
  %base = alloca [2 x i64], align 8
  %gep = getelementptr inbounds [2 x i64], [2 x i64]* %base, i64 0, i64 1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch ]
  %sum = phi i64 [ 0, %entry ], [ %sum.next, %latch ]
  %cmp = icmp slt i64 %i, %n
  br i1 %cmp, label %body, label %exit
body:
  %guard = icmp eq i64 %n, 0
  br i1 %guard, label %read, label %latch
read:
  %value = load i64, i64* %gep, align 8
  %sum.read = add i64 %sum, %value
  br label %latch
latch:
  %sum.next = phi i64 [ %sum, %body ], [ %sum.read, %read ]
  %next = add nuw nsw i64 %i, 1
  br label %loop
exit:
  ret i64 %sum
}
