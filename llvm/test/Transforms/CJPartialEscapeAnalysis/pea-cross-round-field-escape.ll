; RUN: opt < %s '-passes=cj-pea' -cj-disable-partial-ea -S | FileCheck %s
; RUN: opt < %s '-passes=cj-pea' -S | FileCheck %s
; RUN: opt < %s '-passes=cj-pea,cj-pea' -S | FileCheck %s
; RUN: opt < %s '-passes=cj-pea,cj-pea' -cj-disable-partial-ea -S | FileCheck %s

%TypeInfo = type { i8 }
%ObjLayout.Box = type { %TypeInfo*, %ObjLayout.Payload }
%ObjLayout.Payload = type { %TypeInfo*, i8 addrspace(1)* }

@Box.ti = global %TypeInfo zeroinitializer, !RelatedType !0
@Payload.ti = global %TypeInfo zeroinitializer, !RelatedType !1

declare i8 addrspace(1)* @CJ_MCC_NewObject(i8*, i32)
declare void @publish(i8 addrspace(1)*)

; Stand in for the lambda that loads a box and captures its value in a
; thread environment. The call's argument summary describes field escape.
define internal void @publish_field(i8 addrspace(1)* %box) noinline gc "cangjie" {
  %typed = bitcast i8 addrspace(1)* %box to %ObjLayout.Box addrspace(1)*
  %field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box addrspace(1)* %typed, i64 0, i32 1, i32 1
  %value = load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %field
  call void @publish(i8 addrspace(1)* %value)
  ret void
}

declare void @llvm.cj.gcwrite.ref(i8 addrspace(1)*, i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)*)

; %box models a PEA-stackified object from an earlier round.  A later round
; stores a fresh object into its reference field: that payload must stay on
; the heap because the callee publishes the field, while the box stays local.
; The escaping call is deliberately in a different function: the caller must
; propagate its argument summary through the stackified object node.
define void @test() gc "cangjie" {
; CHECK-LABEL: define void @test(
; CHECK: %box = alloca {{.*}}!ea_val
; CHECK-NOT: %payload = alloca
; CHECK: %payload = call {{.*}}@CJ_MCC_NewObject
entry:
  %box = alloca %ObjLayout.Box, align 8, !ea_val !2
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  %payload.field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box* %box, i64 0, i32 1, i32 1
  %payload.as1 = addrspacecast i8 addrspace(1)** %payload.field to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %payload, i8 addrspace(1)* addrspace(1)* %payload.as1, align 8
  %raw = bitcast %ObjLayout.Box* %box to i8*
  %ref = addrspacecast i8* %raw to i8 addrspace(1)*
  call void @publish_field(i8 addrspace(1)* %ref)
  ret void
}

; Exercise the write-barrier path and casts on both sides of the field GEP.
define void @test_gcwrite() gc "cangjie" {
; CHECK-LABEL: define void @test_gcwrite(
; CHECK: %box = alloca {{.*}}!ea_val
; CHECK: %payload = call {{.*}}@CJ_MCC_NewObject
; CHECK: {{(call void @llvm.cj.gcwrite.ref\(|store )}}i8 addrspace(1)* %payload,
entry:
  %box = alloca %ObjLayout.Box, align 8, !ea_val !2
  %box.raw = bitcast %ObjLayout.Box* %box to i8*
  %box.ref = addrspacecast i8* %box.raw to i8 addrspace(1)*
  %box.typed = bitcast i8 addrspace(1)* %box.ref to %ObjLayout.Box addrspace(1)*
  %field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box addrspace(1)* %box.typed, i64 0, i32 1, i32 1
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* %payload, i8 addrspace(1)* %box.ref, i8 addrspace(1)* addrspace(1)* %field)
  call void @publish_field(i8 addrspace(1)* %box.ref)
  ret void
}

; Even an already stackified box must not force its local payload to escape.
define void @test_local_slot() gc "cangjie" {
; CHECK-LABEL: define void @test_local_slot(
; CHECK: alloca { %TypeInfo*, %ObjLayout.Payload }, {{.*}}!ea_val
; CHECK-NOT: call {{.*}}@CJ_MCC_NewObject
; CHECK: ret void
entry:
  %box = alloca %ObjLayout.Box, align 8, !ea_val !2
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  %field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box* %box, i64 0, i32 1, i32 1
  %field.as1 = addrspacecast i8 addrspace(1)** %field to i8 addrspace(1)* addrspace(1)*
  store i8 addrspace(1)* %payload, i8 addrspace(1)* addrspace(1)* %field.as1, align 8
  ret void
}

; Start with a heap box so the repeated-pass RUN also tests a real first-round
; promotion followed by re-analysis of the resulting alloca.
define void @test_promote_then_revisit() gc "cangjie" {
; CHECK-LABEL: define void @test_promote_then_revisit(
; CHECK: alloca { %TypeInfo*, %ObjLayout.Box }, {{.*}}!ea_val
; CHECK-NOT: call {{.*}}@CJ_MCC_NewObject{{.*}}@Box.ti
; CHECK: %payload = call {{.*}}@CJ_MCC_NewObject{{.*}}@Payload.ti
; CHECK: call void @publish_field
entry:
  %box = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Box.ti to i8*), i32 32)
  %typed = bitcast i8 addrspace(1)* %box to %ObjLayout.Box addrspace(1)*
  %field = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box addrspace(1)* %typed, i64 0, i32 1, i32 1
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  call void @llvm.cj.gcwrite.ref(i8 addrspace(1)* %payload, i8 addrspace(1)* %box, i8 addrspace(1)* addrspace(1)* %field)
  call void @publish_field(i8 addrspace(1)* %box)
  ret void
}

; Two pre-promoted containers connect a fresh payload to a callee that
; publishes the value two loads away. Temporary-node elimination must not
; discard the intermediate object before the depth summary reaches it.
define internal void @publish_nested(i8 addrspace(1)* %outer) noinline gc "cangjie" {
  %outer.typed = bitcast i8 addrspace(1)* %outer to %ObjLayout.Box addrspace(1)*
  %slot = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box addrspace(1)* %outer.typed, i64 0, i32 1, i32 1
  %inner = load i8 addrspace(1)*, i8 addrspace(1)* addrspace(1)* %slot
  call void @publish_field(i8 addrspace(1)* %inner)
  ret void
}

define void @test_nested(i1 %allocate) gc "cangjie" {
; CHECK-LABEL: define void @test_nested(
; CHECK: %payload = call {{.*}}@CJ_MCC_NewObject
entry:
  %inner = alloca %ObjLayout.Box, align 8, !ea_val !2
  %outer = alloca %ObjLayout.Box, align 8, !ea_val !2
  %outer.ref = addrspacecast %ObjLayout.Box* %outer to i8 addrspace(1)*
  %inner.ref = addrspacecast %ObjLayout.Box* %inner to i8 addrspace(1)*
  %outer.slot = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box* %outer, i64 0, i32 1, i32 1
  %inner.slot = getelementptr inbounds %ObjLayout.Box, %ObjLayout.Box* %inner, i64 0, i32 1, i32 1
  br i1 %allocate, label %new, label %merge
new:
  %payload = call i8 addrspace(1)* @CJ_MCC_NewObject(i8* bitcast (%TypeInfo* @Payload.ti to i8*), i32 24)
  br label %merge
merge:
  %value = phi i8 addrspace(1)* [ %payload, %new ], [ null, %entry ]
  store i8 addrspace(1)* %value, i8 addrspace(1)** %inner.slot
  store i8 addrspace(1)* %inner.ref, i8 addrspace(1)** %outer.slot
  call void @publish_nested(i8 addrspace(1)* %outer.ref)
  ret void
}

!0 = !{!"ObjLayout.Box"}
!1 = !{!"ObjLayout.Payload"}
!2 = !{}
