; RUN: opt -cj-rewrite-statepoint -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -S < %s | FileCheck %s

; An inbounds GEP over a call that returns its argument still has to reach the
; stack object behind that argument. Record the aggregate in struct-live at
; @ret, but do not relocate its scalar field address at @safepoint.

declare void @safepoint() gc "cangjie"
declare i8 addrspace(1)* @ret(i8 addrspace(1)*)

define i64 @inbounds_gep_over_returned_call() gc "cangjie" {
entry:
  %agg = alloca { i8 addrspace(1)*, i64 }, align 8
  store { i8 addrspace(1)*, i64 } zeroinitializer, { i8 addrspace(1)*, i64 }* %agg, align 8
  %agg.p = addrspacecast { i8 addrspace(1)*, i64 }* %agg to i8 addrspace(1)*
  %c = call i8 addrspace(1)* @ret(i8 addrspace(1)* returned %agg.p)
  %g = getelementptr inbounds i8, i8 addrspace(1)* %c, i64 8
  call void @safepoint()
  %g.i64 = bitcast i8 addrspace(1)* %g to i64 addrspace(1)*
  %v = load i64, i64 addrspace(1)* %g.i64, align 8
  ret i64 %v
}

; CHECK-LABEL: define i64 @inbounds_gep_over_returned_call
; CHECK: call token (...) @llvm.cj.gc.statepoint({{.*}}@ret{{.*}}"struct-live"({ i8 addrspace(1)*, i64 }* %agg)
; CHECK: call token (...) @llvm.cj.gc.statepoint({{.*}}void ()* @safepoint
; CHECK-NOT: "gc-live"
; CHECK-NOT: @llvm.cj.gc.relocate
; CHECK: ret i64
