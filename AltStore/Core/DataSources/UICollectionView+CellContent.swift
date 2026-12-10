//
//  UICollectionView+CellContent.swift
//  AltStore
//
//  Created by Magesh K on 8/9/26.
//  Copyright © 2026 SideStore. All rights reserved.
//
//  SideStore-RU: crash hardening.
//   • Every update must run on the main thread. If an update arrives from a
//     background thread, it is dropped and the list is fully reloaded on the
//     main thread instead (reloadData is always safe).
//   • Before performBatchUpdates, the batch is checked against the data source.
//     If item/section counts would not match (the classic
//     "NSInternalInconsistencyException: Invalid update" crash), the list is
//     reloaded instead of animating. Needs proper testing.
//

@preconcurrency import UIKit

extension UICollectionView: CellContentUpdateableView, CellContentTransactionUpdateable {
    private struct AssociatedKeys {
        static var nestedUpdatesCounter: UInt8 = 0
        static var operations: UInt8 = 0
    }

    private var nestedUpdatesCounter: Int {
        get { objc_getAssociatedObject(self, &AssociatedKeys.nestedUpdatesCounter) as? Int ?? 0 }
        set { objc_setAssociatedObject(self, &AssociatedKeys.nestedUpdatesCounter, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }

    private var operations: [CellContentChange]? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.operations) as? [CellContentChange] }
        set { objc_setAssociatedObject(self, &AssociatedKeys.operations, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    /// Returns false (and schedules a safe reload on the main thread) when called off the main thread.
    private func ensureMainThread(_ caller: String) -> Bool {
        if Thread.isMainThread {
            return true
        }
        debugLog("[UI] \(caller) called off the main thread - falling back to reloadData() on main")
        DispatchQueue.main.async { [weak self] in
            self?.reloadData()
        }
        return false
    }

    public func beginUpdates() {
        guard ensureMainThread("UICollectionView.beginUpdates") else { return }
        if nestedUpdatesCounter == 0 {
            operations = []
        }
        nestedUpdatesCounter += 1
    }

    public func endUpdates() {
        guard ensureMainThread("UICollectionView.endUpdates") else { return }
        guard nestedUpdatesCounter > 0 else { return }
        nestedUpdatesCounter -= 1

        if nestedUpdatesCounter > 0 {
            return
        }

        guard let currentOperations = operations else { return }
        operations = nil

        guard !currentOperations.isEmpty else { return }

        // SideStore-RU: never let an inconsistent batch reach performBatchUpdates.
        guard self.window != nil, self.isBatchConsistent(currentOperations) else {
            debugLog("[UI] Batch update (\(currentOperations.count) changes) does not match data source - using reloadData()")
            self.reloadData()
            return
        }

        var postMoveUpdateChanges = [CellContentChange]()
        for change in currentOperations {
            if change.type == .move, let destinationIndexPath = change.destinationIndexPath {
                let updateChange = CellContentChange(type: .update, currentIndexPath: destinationIndexPath, destinationIndexPath: nil)
                updateChange.rowAnimation = change.rowAnimation
                postMoveUpdateChanges.append(updateChange)
            }
        }

        var updateIndexPaths = [IndexPath]()
        for change in currentOperations {
            if change.sectionIndex == UnknownSectionIndex && change.type == .update, let indexPath = change.currentIndexPath {
                updateIndexPaths.append(indexPath)
            }
        }

        let moveIndexPaths = postMoveUpdateChanges.compactMap { $0.currentIndexPath }
        let allTargetIndexPaths = Array(Set(updateIndexPaths + moveIndexPaths))

        var isFinished = false
        let finish = { [weak self] in
            guard let self = self, !isFinished else { return }
            isFinished = true

            // SideStore-RU: only reconfigure items that still exist after the batch.
            let validIndexPaths = allTargetIndexPaths.filter { self.isExistingIndexPath($0) }
            if !validIndexPaths.isEmpty {
                UIView.performWithoutAnimation {
                    self.reconfigureItems(at: validIndexPaths)
                }
            }
        }

        CATransaction.begin()
        CATransaction.setCompletionBlock {
            finish()
        }

        self.performBatchUpdates({
            for change in currentOperations {
                if change.sectionIndex != UnknownSectionIndex {
                    let indexSet = IndexSet(integer: change.sectionIndex)
                    switch change.type {
                    case .insert: self.insertSections(indexSet)
                    case .delete: self.deleteSections(indexSet)
                    case .update: self.reloadSections(indexSet)
                    default: break
                    }
                } else {
                    switch change.type {
                    case .insert:
                        if let destinationIndexPath = change.destinationIndexPath {
                            self.insertItems(at: [destinationIndexPath])
                        }
                    case .delete:
                        if let currentIndexPath = change.currentIndexPath {
                            self.deleteItems(at: [currentIndexPath])
                        }
                    case .update:
                        break
                    case .move:
                        if let currentIndexPath = change.currentIndexPath, let destinationIndexPath = change.destinationIndexPath {
                            self.moveItem(at: currentIndexPath, to: destinationIndexPath)
                        }
                    }
                }
            }
        }, completion: { _ in
            finish()
        })

        CATransaction.commit()
    }

    public func addChange(_ change: CellContentChange) {
        guard ensureMainThread("UICollectionView.addChange") else { return }

        if nestedUpdatesCounter > 0 {
            operations?.append(change)
            return
        }

        // SideStore-RU: validate single, non-batched changes too.
        guard self.window != nil, self.isBatchConsistent([change]) else {
            debugLog("[UI] Single update does not match data source - using reloadData()")
            self.reloadData()
            return
        }

        self.performBatchUpdates({
            if change.sectionIndex != UnknownSectionIndex {
                let indexSet = IndexSet(integer: change.sectionIndex)
                switch change.type {
                case .insert: self.insertSections(indexSet)
                case .delete: self.deleteSections(indexSet)
                case .update: self.reloadSections(indexSet)
                default: break
                }
            } else {
                switch change.type {
                case .insert:
                    if let destinationIndexPath = change.destinationIndexPath { self.insertItems(at: [destinationIndexPath]) }
                case .delete:
                    if let currentIndexPath = change.currentIndexPath { self.deleteItems(at: [currentIndexPath]) }
                case .update:
                    if let currentIndexPath = change.currentIndexPath {
                        UIView.performWithoutAnimation {
                            self.reconfigureItems(at: [currentIndexPath])
                        }
                    }
                case .move:
                    if let currentIndexPath = change.currentIndexPath, let destinationIndexPath = change.destinationIndexPath {
                        self.moveItem(at: currentIndexPath, to: destinationIndexPath)
                        UIView.performWithoutAnimation {
                            self.reconfigureItems(at: [destinationIndexPath])
                        }
                    }
                }
            }
        }, completion: nil)
    }

    // MARK: - SideStore-RU consistency checks

    /// True if `indexPath` exists in the collection view right now.
    private func isExistingIndexPath(_ indexPath: IndexPath) -> Bool {
        guard indexPath.section >= 0, indexPath.section < self.numberOfSections else { return false }
        return indexPath.item >= 0 && indexPath.item < self.numberOfItems(inSection: indexPath.section)
    }

    /// Checks that applying `changes` to the counts the collection view currently
    /// shows gives exactly the counts the data source reports now.
    /// When in doubt it returns false, which leads to a safe reloadData().
    private func isBatchConsistent(_ changes: [CellContentChange]) -> Bool {
        guard let dataSource = self.dataSource else { return false }

        // Counts the collection view currently shows (before the update).
        let oldSectionCount = self.numberOfSections
        // Counts the data source reports (after the model changed).
        let newSectionCount = dataSource.numberOfSections?(in: self) ?? 1

        var insertedSections = Set<Int>()
        var deletedSections = Set<Int>()
        var reloadedSections = Set<Int>()
        var insertsPerSection = [Int: Int]()   // keyed by NEW section index
        var deletesPerSection = [Int: Int]()   // keyed by OLD section index

        for change in changes {
            if change.sectionIndex != UnknownSectionIndex {
                switch change.type {
                case .insert:
                    guard change.sectionIndex <= newSectionCount - 1 else { return false }
                    insertedSections.insert(change.sectionIndex)
                case .delete:
                    guard change.sectionIndex < oldSectionCount else { return false }
                    deletedSections.insert(change.sectionIndex)
                case .update:
                    guard change.sectionIndex < oldSectionCount else { return false }
                    reloadedSections.insert(change.sectionIndex)
                case .move:
                    return false
                }
                continue
            }

            switch change.type {
            case .insert:
                guard let destination = change.destinationIndexPath else { return false }
                insertsPerSection[destination.section, default: 0] += 1
            case .delete:
                guard let current = change.currentIndexPath, self.isExistingIndexPath(current) else { return false }
                deletesPerSection[current.section, default: 0] += 1
            case .move:
                guard let current = change.currentIndexPath, let destination = change.destinationIndexPath,
                      self.isExistingIndexPath(current) else { return false }
                deletesPerSection[current.section, default: 0] += 1
                insertsPerSection[destination.section, default: 0] += 1
            case .update:
                guard let current = change.currentIndexPath, self.isExistingIndexPath(current) else { return false }
            }
        }

        guard oldSectionCount - deletedSections.count + insertedSections.count == newSectionCount else {
            return false
        }

        // Section inserts/deletes shift section indexes; per-item math gets complicated.
        // Only the simple (and by far most common) case is validated item by item;
        // otherwise only the section count is checked above.
        guard insertedSections.isEmpty && deletedSections.isEmpty else {
            return true
        }

        for section in 0..<newSectionCount where !reloadedSections.contains(section) {
            let oldCount = self.numberOfItems(inSection: section)
            let newCount = dataSource.collectionView(self, numberOfItemsInSection: section)
            let expected = oldCount - deletesPerSection[section, default: 0] + insertsPerSection[section, default: 0]
            guard expected == newCount else { return false }

            if let inserts = insertsPerSection[section], inserts > 0 {
                let maxInsertedItem = changes
                    .filter { $0.sectionIndex == UnknownSectionIndex && ($0.type == .insert || $0.type == .move) }
                    .compactMap { $0.destinationIndexPath }
                    .filter { $0.section == section }
                    .map(\.item)
                    .max() ?? -1
                guard maxInsertedItem < newCount else { return false }
            }
        }

        return true
    }
}

public extension UICollectionView {
    func add(_ change: CellContentChange) {
        self.addChange(change)
    }
}
