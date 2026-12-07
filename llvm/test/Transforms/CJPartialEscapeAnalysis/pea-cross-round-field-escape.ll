; RUN: opt -passes='cj-pea,cj-pea' -S %s | FileCheck %s
;
; Reduced from fun73 in seed 1795013189. The first visit promotes LocalBox
; and the synchronous closure. On the next visit, the closure still exposes
; box.value to fun101, so Class60 must remain on the heap.

%TypeInfo = type { i8 }
%ObjLayout.Class60 = type {}
%ObjLayout.LocalBox = type { i8 addrspace(1)* }
%ObjLayout.Closure = type { i8*, i8*, i8 addrspace(1)* }
%LocalBox = type { %TypeInfo*, i8 addrspace(1)* }
%Closure = type { %TypeInfo*, i8*, i8*, i8 addrspace(1)* }

@Class60.ti = global %TypeInfo zeroinitializer, !RelatedType !0
@LocalBox.ti = global %TypeInfo zeroinitializer, !RelatedType !1
@Closure.ti = global %TypeInfo zeroinitializer, !RelatedType !2

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)
; In the seed, fun101 captures this argument in a thread closure.
declare void @fun101(i8 addrspace(1)*)

define internal void @fun73_lambda(i8 addrspace(1)* %env) gc "cangjie" {
  %e = bitcast i8 addrspace(1)* %env to %Closure addrspace(1)*
  %slot = getelementptr inbounds %Closure, %Closure addrspace(1)* %e, i32 0, i32 3
  %box = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %env, i8 addrspace(1)* addrspace(1)* %slot)
  %b = bitcast i8 addrspace(1)* %box to %LocalBox addrspace(1)*
  %field = getelementptr inbounds %LocalBox, %LocalBox addrspace(1)* %b, i32 0, i32 1
  %value = call i8 addrspace(1)* @llvm.cj.gcread.ref(i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  call void @fun101(i8 addrspace(1)* %value)
  ret void
}

define void @fun73(i1 %blocked) gc "cangjie" {
; CHECK-LABEL: define void @fun73(
; CHECK-DAG: alloca { %TypeInfo*, %ObjLayout.LocalBox }{{.*}}!ea_val
; CHECK-DAG: alloca { %TypeInfo*, %ObjLayout.Closure }{{.*}}!ea_val
; CHECK: call {{.*}}@CJ_MCC_NewObject({{.*}}@Class60.ti
entry:
  br i1 %blocked, label %join, label %alloc

alloc:
  %obj = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Class60.ti to i8*), i32 8)
  br label %join

join:
  %v = phi i8 addrspace(1)* [ %obj, %alloc ], [ null, %entry ]
  %box = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @LocalBox.ti to i8*), i32 16)
  %b = bitcast i8 addrspace(1)* %box to %LocalBox addrspace(1)*
  %field = getelementptr inbounds %LocalBox, %LocalBox addrspace(1)* %b, i32 0, i32 1
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* %v, i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  %env = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Closure.ti to i8*), i32 32)
  %e = bitcast i8 addrspace(1)* %env to %Closure addrspace(1)*
  %slot = getelementptr inbounds %Closure, %Closure addrspace(1)* %e, i32 0, i32 3
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* %box, i8 addrspace(1)* %env, i8 addrspace(1)* addrspace(1)* %slot)
  call void @fun73_lambda(i8 addrspace(1)* %env)
  ret void
}

!0 = !{!"ObjLayout.Class60"}
!1 = !{!"ObjLayout.LocalBox"}
!2 = !{!"ObjLayout.Closure"}
