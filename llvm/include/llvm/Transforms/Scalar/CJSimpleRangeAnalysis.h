//===- CJSimpleRangeAnalysis.h - --------------------------------*- C++ -*-===//
//
// Copyright (c) Huawei Technologies Co., Ltd. 2025. All rights reserved.
// This source file is part of the Cangjie project, licensed under Apache-2.0
// with Runtime Library Exception.
//
// See https://cangjie-lang.cn/pages/LICENSE for license information.
//
//===----------------------------------------------------------------------===//
//
// This file provides interface to "CJ Simple Range Analysis" pass.
//
// This pass implements simple range analysis for integers and floats whose
// values are integers, and optimizes CFG based on the analysis result.
//
//===----------------------------------------------------------------------===//
#ifndef LLVM_TRANSFORMS_SCALAR_CJSIMPLERANGEANALYSIS_H
#define LLVM_TRANSFORMS_SCALAR_CJSIMPLERANGEANALYSIS_H

#include "llvm/ADT/DenseMap.h"
#include "llvm/ADT/SmallPtrSet.h"
#include "llvm/ADT/SmallSet.h"
#include "llvm/ADT/SmallVector.h"
#include "llvm/Analysis/LoopInfo.h"
#include "llvm/IR/ConstantRange.h"
#include "llvm/IR/Dominators.h"
#include "llvm/IR/Function.h"
#include "llvm/IR/PassManager.h"

namespace llvm {
struct CJSimpleRangeAnalysisPass
    : public PassInfoMixin<CJSimpleRangeAnalysisPass> {
  LoopInfo *LI;

  enum ConditionResult : uint64_t { FALSE = 0, TRUE = 1, UNKNOWN = 2 };

  // Record constant range of condition in each BB terminator.
  // pair:
  //  - 0: false branch range
  //  - 1: true branch range
  // Currently, only BBs with a single predecessor are recorded, because of the
  // combinatorial explosion that occurs when there are multiple predecessors
  // and multiple successors.
  struct TermCR {
    ConstantRange TCR = ConstantRange::getFull(64);
    ConstantRange FCR = ConstantRange::getFull(64);
  };
  DenseMap<BasicBlock *, DenseMap<Value *, TermCR>> BBValueCRs;

  // Memoized positives of isProvenIntegerValuedFP paired with the height of
  // their proof (FAdd/FSub/PHI steps down to a proven leaf). The verdict
  // depends only on the def subgraph (and LoopInfo), so it is reusable across
  // the queries from simplifyBinaryInst and processBasicBlock. The depth
  // budget is a property of the query though: a cached proof must still charge
  // its height when reused deeper, otherwise the cap that bounds the proven
  // magnitude is bypassed. Negatives are not memoized (a depth-truncated walk
  // is "unfinished", not "unprovable").
  DenseMap<Value *, unsigned> ProvenIntFP;
  // Values on the current proof recursion stack. Re-entrance means a
  // def-cycle through phis, which can never complete a proof.
  SmallPtrSet<Value *, 16> ProvingIntFP;

  struct ConditionState {
    Value *BV;                // base value
    APInt Diff;               // difference from base value
    CmpInst::Predicate Pred;  // cmp predicate
    ConditionResult PredCR;   // cmp predicate result to succ, determine whether
                              // ConstantRage needs to be inverted.
    int64_t CI;               // cmp constant integer compare value
    BasicBlock *BB = nullptr; // BB to which this condition state belongs
  };

  std::pair<bool, int64_t> getValidConstantInteger(Value *V);

  // Return true if V is provably an integer-valued, finite, non-NaN double at
  // runtime. The FP-to-integer model in getCRs() is sound only for such
  // values. Memoizes positives (with the height of their proof) and cuts
  // def-cycles on top of isProvenIntegerValuedFPImpl. When ProvenHeight is
  // non-null it receives the number of chain steps the proof needed below V.
  bool isProvenIntegerValuedFP(Value *V, unsigned Depth,
                               unsigned *ProvenHeight = nullptr);

  // Height receives the number of FAdd/FSub/PHI steps from V down to a proven
  // leaf on success.
  bool isProvenIntegerValuedFPImpl(Value *V, unsigned Depth, unsigned &Height);

  // Reduce V to (Base, Diff) with V = Base + Diff. When Mag is non-null it
  // accumulates the sum of |constant| along the walk (saturating), which both
  // the fold in simplifyBinaryInst and the FP compare model in
  // checkAndGetConditionBaseDiff use to bound rounding.
  Value *getRangeFromInitValue(Value *V, APInt &APValue,
                               SmallSet<Value *, 8> &Visited, APInt *Mag = nullptr);

  // Accumulate the magnitude of an accepted chain constant into the exactness
  // budget, saturating beyond MaxExactChainMag.
  void accumulateMag(APInt *Mag, int64_t IV);

  // Reduce a phi whose incoming values all reduce to the same (base, diff);
  // return nullptr when the phi must stay its own base (loop-header phi or
  // inconsistent incoming reductions).
  Value *reducePHI(PHINode *Phi, APInt &APValue, SmallSet<Value *, 8> &Visited,
                   APInt *Mag);

  // Reduce "op LHS, C" with op in {add, sub, fadd, fsub} and C an accepted
  // constant: fold C into the running difference, account for its magnitude
  // and continue with LHS.
  Value *reduceBinaryOp(Value *LHS, int64_t IV, bool IsSub, APInt &APValue,
                        SmallSet<Value *, 8> &Visited, APInt *Mag);

  std::pair<Value *, int64_t> checkAndGetConditionBaseDiff(BranchInst *BI,
                                                           APInt &Diff);

  ConditionState findMostRecentConditionBr(BasicBlock *BB, BasicBlock *Succ);

  std::pair<ConstantRange, ConstantRange> getCRs(const ConditionState &Prev,
                                                 const ConditionState &Curr);

  void rewriteUses(BasicBlock *BB, BasicBlock *NewBB,
                   DenseMap<Instruction *, Instruction *> &InstMapping);

  void createJumpBB(BasicBlock *Pred, BasicBlock *BB, BasicBlock *Succ);

  ConditionResult getConditionResult(const ConditionState &Prev,
                                     const ConditionState &Curr);

  void updateBBValueCRs(BasicBlock *BB,
                        MapVector<BasicBlock *, ConditionState> &PredInfo,
                        ConditionState &CurrCS);

  bool processBasicBlock(BasicBlock &BB);
  bool simplifyBinaryInst(Function &F);
  bool runImpl(Function &F, LoopInfo &LI, DominatorTree &DT);

  PreservedAnalyses run(Function &F, FunctionAnalysisManager &AM);
};
} // namespace llvm

#endif