; RUN: opt -passes=cj-simple-opt -S < %s | FileCheck %s
; The callee writes the sret slot before it may throw. Once the sret temp is
; replaced by DST, those writes land on DST, so DST must be dead on the
; exception path.
target triple = "aarch64--linux-gnu"

%S = type { i64, i64 }
%Big = type { %S, %S }
@zeros = private constant [32 x i8] zeroinitializer, align 8

declare void @callee_throws(%S* noalias sret(%S), i1)
declare void @callee_nounwind(%S* noalias sret(%S)) nounwind
declare i32 @__gxx_personality_v0(...)
declare void @sink(i64)
declare void @rethrow()
declare void @llvm.memcpy.p0i8.p0i8.i64(i8* noalias nocapture writeonly, i8* noalias nocapture readonly, i64, i1 immarg)

@saved_dst = global %S* null

; A nounwind call with a local, uncaptured destination can use DST.
; CHECK-LABEL: define void @nounwind_call(
; CHECK: call void @callee_nounwind(%S* noalias sret(%S) %dst)
define void @nounwind_call() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  call void @callee_nounwind(%S* noalias sret(%S) %tmp)
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
}

; CaptureTracking must run even for nounwind calls. The callee may access DST
; through the pointer saved before the call.
; CHECK-LABEL: define void @nounwind_dst_saved(
; CHECK: call void @callee_nounwind(%S* noalias sret(%S) %tmp)
define void @nounwind_dst_saved() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  store %S zeroinitializer, %S* %dst, align 8
  store %S* %dst, %S** @saved_dst
  call void @callee_nounwind(%S* noalias sret(%S) %tmp)
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  store %S* null, %S** @saved_dst
  ret void
}

; Plain call, DST is a local alloca: the frame dies on unwind.
; CHECK-LABEL: define void @plain_call_alloca(
; CHECK: call void @callee_throws(%S* noalias sret(%S) %dst, i1 false)
define void @plain_call_alloca() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  call void @callee_throws(%S* noalias sret(%S) %tmp, i1 false)
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
}

; DST belongs to the caller: never optimized, the write stays observable.
; CHECK-LABEL: define void @plain_call_arg(
; CHECK: call void @callee_throws(%S* noalias sret(%S) %tmp, i1 false)
define void @plain_call_arg(%S* %dst) gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  call void @callee_throws(%S* noalias sret(%S) %tmp, i1 false)
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
}

; Invoke, DST is read after the unwind edge: keep the temp.
; CHECK-LABEL: define void @invoke_dst_live(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @invoke_dst_live() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  br label %cont
lpad:
  %lp = landingpad token catch i8* null
  br label %cont
cont:
  %f = getelementptr inbounds %S, %S* %dst, i64 0, i32 0
  %v = load i64, i64* %f, align 8
  call void @sink(i64 %v)
  ret void
}

; Invoke, DST is not used on the unwind path: the replacement is safe.
; CHECK-LABEL: define void @invoke_dst_dead(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %dst, i1 true)
define void @invoke_dst_dead() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  call void @rethrow()
  unreachable
}

; Invoke, DST is fully overwritten before it is read: the replacement is safe.
; CHECK-LABEL: define void @invoke_dst_killed(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %dst, i1 true)
define void @invoke_dst_killed() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  %zero = alloca %S, align 8
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  br label %cont
lpad:
  %lp = landingpad token catch i8* null
  %z = bitcast %S* %zero to i8*
  %d2 = bitcast %S* %dst to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d2, i8* align 8 %z, i64 16, i1 false)
  br label %cont
cont:
  %f = getelementptr inbounds %S, %S* %dst, i64 0, i32 0
  %v = load i64, i64* %f, align 8
  call void @sink(i64 %v)
  ret void
}

; Invoke, DST belongs to the caller. The unwind path never reads it here, but
; the caller reads it after this function returns.
; CHECK-LABEL: define void @invoke_dst_arg(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @invoke_dst_arg(%S* %dst) gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  ret void
}

; Nounwind call, but DST belongs to the caller: still not optimized.
; CHECK-LABEL: define void @nounwind_call_arg(
; CHECK: call void @callee_nounwind(%S* noalias sret(%S) %tmp)
define void @nounwind_call_arg(%S* %dst) gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  call void @callee_nounwind(%S* noalias sret(%S) %tmp)
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
}

; A write to a sibling field has the same size as DST but does not cover it.
; CHECK-LABEL: define void @kill_sibling_field(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @kill_sibling_field() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %base = alloca %Big, align 8
  %tmp = alloca %S, align 8
  %dst = getelementptr inbounds %Big, %Big* %base, i64 0, i32 1
  %sib = getelementptr inbounds %Big, %Big* %base, i64 0, i32 0
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  %sb = bitcast %S* %sib to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %sb, i8* bitcast ([32 x i8]* @zeros to i8*), i64 16, i1 false)
  %f = getelementptr inbounds %S, %S* %dst, i64 0, i32 0
  %v = load i64, i64* %f, align 8
  call void @sink(i64 %v)
  ret void
}

; A memcpy whose source lies inside DST reads the old value of DST.
; CHECK-LABEL: define void @kill_self_source(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @kill_self_source() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  %d2 = bitcast %S* %dst to i8*
  %src = getelementptr inbounds %S, %S* %dst, i64 0, i32 0
  %s2 = bitcast i64* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d2, i8* align 8 %s2, i64 16, i1 false)
  ret void
}

; A write that covers the whole base object covers DST and reads nothing.
; CHECK-LABEL: define void @kill_whole_base(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %dst, i1 true)
define void @kill_whole_base() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %base = alloca %Big, align 8
  %tmp = alloca %S, align 8
  %dst = getelementptr inbounds %Big, %Big* %base, i64 0, i32 1
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  %b = bitcast %Big* %base to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %b, i8* bitcast ([32 x i8]* @zeros to i8*), i64 32, i1 false)
  %f = getelementptr inbounds %S, %S* %dst, i64 0, i32 0
  %v = load i64, i64* %f, align 8
  call void @sink(i64 %v)
  ret void
}

; The handler recovers DST through a pointer saved before the invoke.
; CHECK-LABEL: define void @invoke_dst_saved(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @invoke_dst_saved() gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  %slot = alloca %S*
  store %S* %dst, %S** %slot
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  %p = load %S*, %S** %slot
  %f = getelementptr inbounds %S, %S* %p, i64 0, i32 0
  %v = load i64, i64* %f, align 8
  call void @sink(i64 %v)
  ret void
}

declare void @llvm.memmove.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)

; Different SSA bases can alias when the source is selected before the call.
; CHECK-LABEL: define void @kill_unknown_source(
; CHECK: invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
define void @kill_unknown_source(i1 %cond) gc "cangjie" personality i32 (...)* @__gxx_personality_v0 {
entry:
  %tmp = alloca %S, align 8
  %dst = alloca %S, align 8
  %other = alloca %S
  %src = select i1 %cond, %S* %dst, %S* %other
  invoke void @callee_throws(%S* noalias sret(%S) %tmp, i1 true)
          to label %normal unwind label %lpad
normal:
  %d = bitcast %S* %dst to i8*
  %t = bitcast %S* %tmp to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* align 8 %d, i8* align 8 %t, i64 16, i1 false)
  ret void
lpad:
  %lp = landingpad token catch i8* null
  %d2 = bitcast %S* %dst to i8*
  %s2 = bitcast %S* %src to i8*
  call void @llvm.memmove.p0i8.p0i8.i64(i8* align 8 %d2, i8* align 8 %s2, i64 16, i1 false)
  %field = getelementptr %S, %S* %dst, i64 0, i32 0
  %value = load i64, i64* %field
  call void @sink(i64 %value)
  ret void
}
