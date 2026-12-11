; RUN: opt -passes=cj-generic-intrinsic-opt --cangjie-pipeline -S < %s | FileCheck %s
;
; RefValue::getTypeInfoGVParam walks the users of an internal function F to
; learn the TypeInfo of one of F's parameters.  A user that is a call but does
; not call F (F's address is passed as an argument of that call) says nothing
; about the parameter, and an indirect callee can pass an object of any type.
; The operand of such a user used to be fed into the inference anyway, so a
; wrong but unique TypeInfo could be accepted and a generic barrier lowered to
; a plain memcpy.

%TypeInfo = type { i8*, i8, i8, i16, i32, i8*, i32, i8, i8, i16, i32*, i8*, i8*, i8*, %TypeInfo*, i8**, i8*, i8* }

@"Int64.ti" = external global %TypeInfo #0

declare noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32) #1
declare void @llvm.cj.gcwrite.generic(i8 addrspace(1)* nocapture %0, i8 addrspace(1)* nocapture writeonly %1, i8 addrspace(1)* noalias nocapture readonly %2, i32 %3) #2
declare void @run(void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*)*, i8 addrspace(1)*, i8 addrspace(1)*)
declare void @run2(void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*)*)

; Every user of @direct_callee calls it, so the TypeInfo of %src is known and
; the barrier is lowered.  This is the behaviour that must be kept.
; CHECK-LABEL: define internal void @direct_callee(
; CHECK: %[[SRC:.*]] = getelementptr i8, i8 addrspace(1)* %src, i{{32|64}} 8
; CHECK-NEXT: call void @llvm.memcpy.p1i8.p1i8.i64(i8 addrspace(1)* align 8 %field, i8 addrspace(1)* align 8 %[[SRC]], i64 8, i1 false)
define internal void @direct_callee(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
  ret void
}

define void @direct_caller(i8 addrspace(1)* %b, i8 addrspace(1)* %f) {
  %o = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"Int64.ti" to i8*), i32 8)
  call void @direct_callee(i8 addrspace(1)* %b, i8 addrspace(1)* %f, i8 addrspace(1)* %o)
  ret void
}

; @escaped_callee is called directly with an Int64 object as well, but it is
; also handed to @run, and @run may call it with an object that contains refs.
; The barrier must stay: the third argument of the call to @run is an Int64
; object, which used to be mistaken for @escaped_callee's %src and made the
; inference settle on the primitive TypeInfo of Int64.
; CHECK-LABEL: define internal void @escaped_callee(
; CHECK-NEXT: call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
define internal void @escaped_callee(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
  ret void
}

define void @escaped_caller1(i8 addrspace(1)* %b, i8 addrspace(1)* %f) {
  %o = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"Int64.ti" to i8*), i32 8)
  call void @escaped_callee(i8 addrspace(1)* %b, i8 addrspace(1)* %f, i8 addrspace(1)* %o)
  ret void
}

define void @escaped_caller2(i8 addrspace(1)* %x) {
  %o2 = call noalias i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @"Int64.ti" to i8*), i32 8)
  call void @run(void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*)* @escaped_callee, i8 addrspace(1)* %x, i8 addrspace(1)* %o2)
  ret void
}

; @oob_callee escapes into @run2, whose argument list is shorter than the
; parameter index of @oob_callee.  Reading that operand used to run out of
; range.  The barrier must stay.
; CHECK-LABEL: define internal void @oob_callee(
; CHECK-NEXT: call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
define internal void @oob_callee(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src) gc "cangjie" {
  call void @llvm.cj.gcwrite.generic(i8 addrspace(1)* %base, i8 addrspace(1)* %field, i8 addrspace(1)* %src, i32 8)
  ret void
}

define void @oob_caller() {
  call void @run2(void (i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)*)* @oob_callee)
  ret void
}

attributes #0 = { "CFileKlass" }
attributes #1 = { nounwind "cj-heapmalloc" "cj-runtime" }
attributes #2 = { argmemonly mustprogress nounwind willreturn }
