; Copyright (c) Huawei Technologies Co., Ltd. 2026. All rights reserved.
; This source file is part of the Cangjie project, licensed under Apache-2.0
; with Runtime Library Exception.

; See https://cangjie-lang.cn/pages/LICENSE for license information.

; RUN: opt -cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s
; RUN: opt -passes=cj-rewrite-statepoint -cj-rewrite-statepoint-test-opt-level=2 -S < %s | FileCheck %s
;
; CJRewriteStatepoint inserts a zero initializer for a stack struct that is
; reachable through a phi/select, so that a safepoint cannot make the GC scan
; uninitialized reference slots.  eliminateDeadMemset drops that initializer
; again once every reference slot it initializes has been overwritten by a
; write that provably runs before the struct can be observed.
;
; A write only discharges the slots it actually covers: a store to the non-GC
; header (the TypeInfo pointer at offset 0 in Cangjie IR) or a write to a single
; reference slot leaves the other slots uninitialized, so the initializer has to
; stay.  Likewise nothing between the initializer and the overwrite may be able
; to observe the slots: a safepoint would scan them, and a transfer may read the
; very object it writes.
;
; %rec is a typical Cangjie aggregate: a TypeInfo header at offset 0 followed by
; two reference fields at offsets 8 and 16, so an initializer covers 24 bytes.

target triple = "x86_64-unknown-linux-gnu"

%rec = type { i64, i8 addrspace(1)*, i8 addrspace(1)* }

declare void @stack_check()
declare void @maybe_gc() gc "cangjie"
declare void @sink(%rec addrspace(1)*)
declare void @llvm.memset.p0i8.i64(i8* writeonly, i8, i64, i1 immarg)
declare void @llvm.memcpy.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)
declare void @llvm.memmove.p0i8.p0i8.i64(i8*, i8*, i64, i1 immarg)
declare void @llvm.lifetime.start.p0i8(i64 immarg, i8* nocapture)

; Only the header is written, so both reference slots still need the
; initializer.

; CHECK-LABEL: define void @keep_header_only
; CHECK:         [[OBJ:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE:%.*]] = bitcast %rec* [[OBJ]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE]], i8 0, i64 24, i1 false)
; CHECK:         [[HDR:%.*]] = bitcast %rec* [[OBJ]] to i64*
; CHECK-NEXT:    store i64 0, i64* [[HDR]], align 8

define void @keep_header_only(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %hdr = bitcast %rec* %obj to i64*
  store i64 0, i64* %hdr, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; Both reference slots are written after the initializer, so the initializer is
; redundant and is removed.  The optimization is still performed, it is only
; narrowed to the slots a write really covers.

; CHECK-LABEL: define void @drop_all_slots
; CHECK:         [[OBJ2:%.*]] = alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         [[FLD0:%.*]] = getelementptr inbounds %rec, %rec* [[OBJ2]], i64 0, i32 1
; CHECK-NEXT:    store i8 addrspace(1)* null, i8 addrspace(1)** [[FLD0]], align 8
; CHECK-NEXT:    [[FLD1:%.*]] = getelementptr inbounds %rec, %rec* [[OBJ2]], i64 0, i32 2
; CHECK-NEXT:    store i8 addrspace(1)* null, i8 addrspace(1)** [[FLD1]], align 8

define void @drop_all_slots(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A lifetime-region initializer is a candidate just like an entry-block one.

; CHECK-LABEL: define void @drop_lifetime_initializer
; CHECK:         [[OBJ_LIFETIME:%.*]] = alloca %rec
; CHECK:         call void @llvm.lifetime.start.p0i8(i64 24
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store i8 addrspace(1)* null
; CHECK:         store i8 addrspace(1)* null

define void @drop_lifetime_initializer(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  call void @llvm.lifetime.start.p0i8(i64 24, i8* %base)
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A zero fill written by the program itself covers the whole object, so it
; initializes both slots and the inserted initializer is redundant.

; CHECK-LABEL: define void @drop_by_zero_fill
; CHECK-NOT:     call void @llvm.memset.p0i8.i64(i8* align 8
; CHECK:         call void @llvm.memset.p0i8.i64(i8* %base, i8 0, i64 24, i1 false)

define void @drop_by_zero_fill(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  call void @llvm.memset.p0i8.i64(i8* %base, i8 0, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; Integer zero stores are equivalent to null references for initialization.

; CHECK-LABEL: define void @drop_by_zero_stores
; CHECK:         alloca %rec
; CHECK-NOT:     call void @llvm.memset
; CHECK:         store i64 0
; CHECK-NEXT:    getelementptr inbounds %rec
; CHECK-NEXT:    bitcast i8 addrspace(1)**
; CHECK-NEXT:    store i64 0

define void @drop_by_zero_stores(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  %word0 = bitcast i8 addrspace(1)** %fld0 to i64*
  store i64 0, i64* %word0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  %word1 = bitcast i8 addrspace(1)** %fld1 to i64*
  store i64 0, i64* %word1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; One zero fill can cover multiple consecutive reference slots.

; CHECK-LABEL: define void @drop_by_wide_zero_fill
; CHECK-NOT:     call void @llvm.memset.p0i8.i64(i8* align 8 {{.*}}, i8 0, i64 24
; CHECK:         call void @llvm.memset.p0i8.i64(i8* %payload, i8 0, i64 16, i1 false)

define void @drop_by_wide_zero_fill(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %payload = getelementptr inbounds i8, i8* %base, i64 8
  call void @llvm.memset.p0i8.i64(i8* %payload, i8 0, i64 16, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A write that starts before a slot but ends inside it is not full coverage.

; CHECK-LABEL: define void @keep_straddling_zero_store
; CHECK:         alloca %rec
; CHECK-NEXT:    bitcast %rec*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 {{.*}}, i8 0, i64 24, i1 false)

define void @keep_straddling_zero_store(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %offset = getelementptr inbounds i8, i8* %base, i64 4
  %word = bitcast i8* %offset to i64*
  store i64 0, i64* %word, align 4
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A narrow write does not cover a complete pointer slot.

; CHECK-LABEL: define void @keep_narrow_zero_store
; CHECK:         alloca %rec
; CHECK-NEXT:    bitcast %rec*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 {{.*}}, i8 0, i64 24, i1 false)

define void @keep_narrow_zero_store(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  %word = bitcast i8 addrspace(1)** %fld0 to i32*
  store i32 0, i32* %word, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; Only one of the two reference slots is written, so the initializer is still
; required for the other one.

; CHECK-LABEL: define void @keep_partial_slots
; CHECK:         [[OBJ3:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE3:%.*]] = bitcast %rec* [[OBJ3]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE3]], i8 0, i64 24, i1 false)
; CHECK:         [[FLD2:%.*]] = getelementptr inbounds %rec, %rec* [[OBJ3]], i64 0, i32 1
; CHECK-NEXT:    store i8 addrspace(1)* null, i8 addrspace(1)** [[FLD2]], align 8

define void @keep_partial_slots(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A safepoint between the initializer and the writes makes the slots live before
; they are written, so the initializer cannot be removed.

; CHECK-LABEL: define void @keep_safepoint_between
; CHECK:         [[OBJ4:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE4:%.*]] = bitcast %rec* [[OBJ4]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE4]], i8 0, i64 24, i1 false)

define void @keep_safepoint_between(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  call void @maybe_gc()
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; The transfer copies the object onto itself, so its source is the uninitialized
; slot.  It cannot stand in for the initializer.

; CHECK-LABEL: define void @keep_self_transfer
; CHECK:         [[OBJ5:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE5:%.*]] = bitcast %rec* [[OBJ5]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE5]], i8 0, i64 24, i1 false)

define void @keep_self_transfer(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %base, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; The writes are in another block, so they are not known to run before the
; initializer can be observed and the initializer is kept.

; CHECK-LABEL: define void @keep_redef_in_other_block
; CHECK:         [[OBJ6:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE6:%.*]] = bitcast %rec* [[OBJ6]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE6]], i8 0, i64 24, i1 false)

define void @keep_redef_in_other_block(i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  br label %bb0

bb0:
  %fld0 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 1
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld0, align 8
  %fld1 = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %fld1, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A copy of the whole object from a pointer argument initializes every reference
; slot at once; this is the shape the frontend emits when an aggregate argument
; is passed by value, so the inserted initializer is redundant.

; CHECK-LABEL: define void @drop_by_argument_copy
; CHECK-NOT:     call void @llvm.memset
; CHECK:         call void @llvm.memcpy.p0i8.p0i8.i64

define void @drop_by_argument_copy(%rec* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcbase = bitcast %rec* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %srcbase, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; The source is chosen by a select, so it may be the object itself and the copy
; may forward the uninitialized slots.

; CHECK-LABEL: define void @keep_select_copy
; CHECK:         [[OBJ7:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE7:%.*]] = bitcast %rec* [[OBJ7]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE7]], i8 0, i64 24, i1 false)

define void @keep_select_copy(i8* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %sel = select i1 true, i8* %src, i8* %base
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %sel, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; The copy stops before the last reference slot.  That slot is stored separately,
; so accepting the partial copy would let every slot look initialized; rejecting
; it is therefore the only reason the initializer stays.

; CHECK-LABEL: define void @keep_partial_copy
; CHECK:         [[OBJ8:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE8:%.*]] = bitcast %rec* [[OBJ8]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE8]], i8 0, i64 24, i1 false)

define void @keep_partial_copy(%rec* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcbase = bitcast %rec* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %srcbase, i64 16, i1 false)
  %last = getelementptr inbounds %rec, %rec* %obj, i64 0, i32 2
  store i8 addrspace(1)* null, i8 addrspace(1)** %last, align 8
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A volatile copy is an observable access, so it cannot stand in for the
; initializer.

; CHECK-LABEL: define void @keep_volatile_copy
; CHECK:         [[OBJ9:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE9:%.*]] = bitcast %rec* [[OBJ9]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE9]], i8 0, i64 24, i1 false)

define void @keep_volatile_copy(%rec* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcbase = bitcast %rec* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %srcbase, i64 24, i1 true)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; A source computed by a GEP can point into any object, so it is not accepted
; either.

; CHECK-LABEL: define void @keep_gep_copy
; CHECK:         [[OBJ10:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE10:%.*]] = bitcast %rec* [[OBJ10]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE10]], i8 0, i64 24, i1 false)

define void @keep_gep_copy(i8* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcgep = getelementptr inbounds i8, i8* %src, i64 8
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %base, i8* %srcgep, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; Only an ordinary memcpy is accepted.  A full-object memmove from the same
; argument must not discharge the slots.

; CHECK-LABEL: define void @keep_memmove_copy
; CHECK:         [[OBJ11:%.*]] = alloca %rec
; CHECK-NEXT:    [[BASE11:%.*]] = bitcast %rec* [[OBJ11]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE11]], i8 0, i64 24, i1 false)

define void @keep_memmove_copy(%rec* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, align 8
  %base = bitcast %rec* %obj to i8*
  %srcbase = bitcast %rec* %src to i8*
  call void @llvm.memmove.p0i8.p0i8.i64(i8* %base, i8* %srcbase, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}

; The destination must be the start of the object.  Use a two-element alloca so
; the offset copy remains in bounds while its length equals the element size.

; CHECK-LABEL: define void @keep_offset_dest_copy
; CHECK:         [[OBJ12:%.*]] = alloca %rec, i64 2
; CHECK-NEXT:    [[BASE12:%.*]] = bitcast %rec* [[OBJ12]] to i8*
; CHECK-NEXT:    call void @llvm.memset.p0i8.i64(i8* align 8 [[BASE12]], i8 0, i64 24, i1 false)

define void @keep_offset_dest_copy(%rec* %src, i1 %cond) gc "cangjie" {
entry:
  call void @stack_check()
  %obj = alloca %rec, i64 2, align 8
  %base = bitcast %rec* %obj to i8*
  %dst = getelementptr inbounds i8, i8* %base, i64 8
  %srcbase = bitcast %rec* %src to i8*
  call void @llvm.memcpy.p0i8.p0i8.i64(i8* %dst, i8* %srcbase, i64 24, i1 false)
  %sink = select i1 %cond, %rec* %obj, %rec* %obj
  %casted = addrspacecast %rec* %sink to %rec addrspace(1)*
  call void @sink(%rec addrspace(1)* %casted)
  ret void
}
