; RUN: opt -passes=cj-simple-opt -S < %s | FileCheck %s

%ObjLayout.Object = type { %KlassInfo.0* }
%KlassInfo.0 = type { i32, i32, %BitMap*, i8*, i8**, i64*, i64*, i64*, i32, [0 x i8*] }
%BitMap = type { i32, [0 x i8] }
%ArrayBase = type { %ObjLayout.Object, i64 }
%ArrayLayout.Int64 = type { %ArrayBase, [0 x i64] }

declare { i64, i1 } @llvm.sadd.with.overflow.i64(i64, i64)
declare { i64, i1 } @llvm.smul.with.overflow.i64(i64, i64)
declare { i64, i1 } @llvm.uadd.with.overflow.i64(i64, i64)

; Use a signed no-wrap bound so that the bound matcher does not mask
; failures in the nonnegative index proof.
; CHECK-LABEL: @add_without_nsw(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %then, label %exit
define i1 @add_without_nsw(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %idx = add i64 %size, 9223372036854775807
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @mul_without_nsw(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %then, label %exit
define i1 @mul_without_nsw(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %idx = mul i64 %size, 4611686018427388416
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @sadd_overflow_untested(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %then, label %exit
define i1 @sadd_overflow_untested(%ArrayLayout.Int64 addrspace(1)* %arr, %ArrayLayout.Int64 addrspace(1)* %arr2) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %base2 = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr2, i32 0, i32 0
  %size2.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base2, i32 0, i32 1
  %size2 = load i64, i64 addrspace(1)* %size2.gep, align 8
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %size, i64 %size2)
  %idx = extractvalue { i64, i1 } %sum, 0
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @smul_overflow_untested(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %then, label %exit
define i1 @smul_overflow_untested(%ArrayLayout.Int64 addrspace(1)* %arr, %ArrayLayout.Int64 addrspace(1)* %arr2) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %base2 = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr2, i32 0, i32 0
  %size2.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base2, i32 0, i32 1
  %size2 = load i64, i64 addrspace(1)* %size2.gep, align 8
  %sum = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %size, i64 %size2)
  %idx = extractvalue { i64, i1 } %sum, 0
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @uadd_overflow_untested(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %then, label %exit
define i1 @uadd_overflow_untested(%ArrayLayout.Int64 addrspace(1)* %arr, %ArrayLayout.Int64 addrspace(1)* %arr2) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %base2 = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr2, i32 0, i32 0
  %size2.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base2, i32 0, i32 1
  %size2 = load i64, i64 addrspace(1)* %size2.gep, align 8
  %sum = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 %size, i64 %size2)
  %idx = extractvalue { i64, i1 } %sum, 0
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @sadd_overflow_on_overflow_edge(
; CHECK: %c0 = icmp ult i64 %idx, %size
; CHECK: br i1 %c0, label %ret1, label %exit
define i1 @sadd_overflow_on_overflow_edge(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %size, i64 1)
  %idx = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %body, label %exit
body:
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %then, label %exit
then:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %ret1, label %exit
ret1:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @add_nsw(
; CHECK: br i1 true, label %then, label %exit
define i1 @add_nsw(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %idx = add nsw i64 1, 1
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @mul_nsw(
; CHECK: br i1 true, label %then, label %exit
define i1 @mul_nsw(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %idx = mul nsw i64 2, 2
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @sadd_overflow_tested(
; CHECK: br i1 true, label %then, label %exit
define i1 @sadd_overflow_tested(%ArrayLayout.Int64 addrspace(1)* %a, %ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %abase = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %a, i32 0, i32 0
  %asize.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %abase, i32 0, i32 1
  %asize = load i64, i64 addrspace(1)* %asize.gep, align 8
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %asize, i64 1)
  %idx = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %throw, label %ok
throw:
  ret i1 false
ok:
  %bound = add nsw i64 %size, -1
  %c1 = icmp slt i64 %idx, %bound
  br i1 %c1, label %body, label %exit
body:
  %c0 = icmp ult i64 %idx, %size
  br i1 %c0, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; CHECK-LABEL: @sadd_overflow_tested_loop(
; CHECK: br i1 true, label %advance, label %exit
define i1 @sadd_overflow_tested_loop(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %last = add nsw i64 %size, -1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %advance ]
  %more = icmp slt i64 %i, %last
  br i1 %more, label %body, label %exit
body:
  %c0 = icmp ult i64 %i, %size
  br i1 %c0, label %advance, label %exit
advance:
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %i, i64 1)
  %next = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %exit, label %loop
exit:
  ret i1 false
}

; CHECK-LABEL: @smul_overflow_tested_loop(
; CHECK: br i1 true, label %advance, label %exit
define i1 @smul_overflow_tested_loop(%ArrayLayout.Int64 addrspace(1)* %arr) {
entry:
  %base = getelementptr inbounds %ArrayLayout.Int64, %ArrayLayout.Int64 addrspace(1)* %arr, i32 0, i32 0
  %size.gep = getelementptr inbounds %ArrayBase, %ArrayBase addrspace(1)* %base, i32 0, i32 1
  %size = load i64, i64 addrspace(1)* %size.gep, align 8
  %last = add nsw i64 %size, -1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %advance ]
  %more = icmp slt i64 %i, %last
  br i1 %more, label %body, label %exit
body:
  %c0 = icmp ult i64 %i, %size
  br i1 %c0, label %advance, label %exit
advance:
  %sum = call { i64, i1 } @llvm.smul.with.overflow.i64(i64 %i, i64 1)
  %next = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %exit, label %loop
exit:
  ret i1 false
}

; The no-overflow edge dominates the incoming block, not the loop header.
; CHECK-LABEL: @split_backedge(
; CHECK: br i1 true, label %latch, label %exit
define void @split_backedge(i64 %size) {
entry:
  %last = add nsw i64 %size, -1
  br label %loop
loop:
  %i = phi i64 [ 0, %entry ], [ %next, %latch.ok ]
  %more = icmp slt i64 %i, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i64 %i, %size
  br i1 %in.bounds, label %latch, label %exit
latch:
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %i, i64 1)
  %next = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %exit, label %latch.ok
latch.ok:
  br label %loop
exit:
  ret void
}

; The first iteration sends INT64_MIN to the PHI on overflow. A later
; non-overflowing addition cannot prove that the previous index is safe.
; CHECK-LABEL: @overflow_backedge(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @overflow_backedge(i64 %size) {
entry:
  %last = add nsw i64 %size, -1
  br label %loop
loop:
  %i = phi i64 [ 1, %entry ], [ %next, %loop ]
  %sum = call { i64, i1 } @llvm.sadd.with.overflow.i64(i64 %i, i64 9223372036854775807)
  %next = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %loop, label %check
check:
  %more = icmp slt i64 %i, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i64 %i, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}

; Unsigned no-wrap still permits the result to have its sign bit set.
; CHECK-LABEL: @uadd_no_unsigned_overflow(
; CHECK: br i1 %in.bounds, label %then, label %exit
define i1 @uadd_no_unsigned_overflow(i64 %size) {
entry:
  %sum = call { i64, i1 } @llvm.uadd.with.overflow.i64(i64 9223372036854775807, i64 1)
  %idx = extractvalue { i64, i1 } %sum, 0
  %ov = extractvalue { i64, i1 } %sum, 1
  br i1 %ov, label %exit, label %check
check:
  %last = add nsw i64 %size, -1
  %more = icmp slt i64 %idx, %last
  br i1 %more, label %body, label %exit
body:
  %in.bounds = icmp ult i64 %idx, %size
  br i1 %in.bounds, label %then, label %exit
then:
  ret i1 true
exit:
  ret i1 false
}
