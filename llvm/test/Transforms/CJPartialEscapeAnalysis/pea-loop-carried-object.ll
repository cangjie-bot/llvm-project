; RUN: opt -passes=cj-pea -cj-disable-partial-ea -S < %s | FileCheck %s
; RUN: opt -passes=cj-pea -S < %s | FileCheck %s

%BitMap = type { i32, [0 x i8] }
%TypeInfo = type { i8*, i8, i8, i16, i32, %BitMap*, i32, i8, i8, i32*, i8*, i8*, i8*, %TypeInfo*, i8*, i8* }
%ObjLayout.d.Node = type { i64 }
@"std.core$Object.ti" = external global %TypeInfo
@Node.ti = internal global %TypeInfo { i8* null, i8 -128, i8 0, i16 2, i32 16, %BitMap* null, i32 0, i8 8, i8 0, i32* null, i8* null, i8* null, i8* null, %TypeInfo* @"std.core$Object.ti", i8* null, i8* null }, !RelatedType !0

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)

; An inlined initial value may already be on the stack. The store to cur
; must not overwrite the previous iteration's field before the load.
; CHECK-LABEL: @stack_init(
; CHECK: %cur = call {{.*}}@CJ_MCC_NewObject
; CHECK: ret i64
define i64 @stack_init(i64 %n) gc "cangjie" {
entry:
  %init = alloca i64, align 8
  store i64 -1, i64* %init
  %first = addrspacecast i64* %init to i64 addrspace(1)*
  br label %loop

loop:
  %prev = phi i64 addrspace(1)* [ %first, %entry ], [ %field, %loop ]
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %cur = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Node.ti to i8*), i32 16)
  %addr = getelementptr i8, i8 addrspace(1)* %cur, i64 8
  %field = bitcast i8 addrspace(1)* %addr to i64 addrspace(1)*
  store i64 %i, i64 addrspace(1)* %field
  %value = load i64, i64 addrspace(1)* %prev
  %next = add i64 %i, 1
  %done = icmp uge i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i64 %value
}

; A null initial value must not hide either source of the backedge, even
; through a stack slot. The unrelated loop-local object can still be promoted.
; CHECK-LABEL: @null_init(
; CHECK: alloca { %TypeInfo*, %ObjLayout.d.Node }{{.*}}!ea_val
; CHECK: %a = call {{.*}}@CJ_MCC_NewObject
; CHECK: %b = call {{.*}}@CJ_MCC_NewObject
; CHECK-NOT: @CJ_MCC_NewObject
; CHECK: ret i1
define i1 @null_init(i1 %choose, i64 %n) gc "cangjie" {
entry:
  br label %loop

loop:
  %prev = phi i8 addrspace(1)* [ null, %entry ], [ %cur, %loop ]
  %i = phi i64 [ 0, %entry ], [ %next, %loop ]
  %a = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Node.ti to i8*), i32 16)
  %b = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Node.ti to i8*), i32 16)
  %slot = alloca i8 addrspace(1)*
  store i8 addrspace(1)* %b, i8 addrspace(1)** %slot
  %loaded = load i8 addrspace(1)*, i8 addrspace(1)** %slot
  %cur = select i1 %choose, i8 addrspace(1)* %a, i8 addrspace(1)* %loaded
  %same = icmp eq i8 addrspace(1)* %prev, %cur
  %local = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Node.ti to i8*), i32 16)
  %addr = getelementptr i8, i8 addrspace(1)* %local, i64 8
  %field = bitcast i8 addrspace(1)* %addr to i64 addrspace(1)*
  store i64 %i, i64 addrspace(1)* %field
  %value = load i64, i64 addrspace(1)* %field
  %next = add i64 %value, 1
  %done = icmp uge i64 %next, %n
  br i1 %done, label %exit, label %loop

exit:
  ret i1 %same
}

!0 = !{!"ObjLayout.d.Node"}
