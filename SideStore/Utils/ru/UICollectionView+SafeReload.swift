//
//  UICollectionView+SafeReload.swift
//  SideStore-RU
//
//  Safe replacements for reloadItems / reloadSections.
//  These are often called from completion handlers with an index path that was
//  captured BEFORE an install/update finished. If the list changed in between,
//  UIKit throws "NSInternalInconsistencyException" and the app crashes.
//  Here we check the index paths against the data source and fall back to
//  reloadData() (always safe) when anything does not match.
//  Always runs on the main thread. Needs proper testing.
//

import UIKit

extension UICollectionView {

    func safeReloadItems(at indexPaths: [IndexPath]) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.safeReloadItems(at: indexPaths)
            }
            return
        }
        guard !indexPaths.isEmpty else { return }

        let allValid = indexPaths.allSatisfy { indexPath in
            self.sectionMatchesDataSource(indexPath.section) &&
            indexPath.item >= 0 &&
            indexPath.item < self.numberOfItems(inSection: indexPath.section)
        }

        if allValid {
            self.reloadItems(at: indexPaths)
        } else {
            debugLog("[UI] safeReloadItems: stale index paths \(indexPaths) - using reloadData()")
            self.reloadData()
        }
    }

    func safeReloadSections(_ sections: IndexSet) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.safeReloadSections(sections)
            }
            return
        }
        guard !sections.isEmpty else { return }

        let allValid = sections.allSatisfy { self.sectionMatchesDataSource($0) }
        if allValid {
            self.reloadSections(sections)
        } else {
            debugLog("[UI] safeReloadSections: stale sections \(Array(sections)) - using reloadData()")
            self.reloadData()
        }
    }

    /// True when the section exists and the collection view's section/item counts
    /// still match what the data source reports.
    private func sectionMatchesDataSource(_ section: Int) -> Bool {
        guard let dataSource = self.dataSource else { return false }
        let sectionCount = self.numberOfSections
        let dataSourceSectionCount = dataSource.numberOfSections?(in: self) ?? 1
        guard sectionCount == dataSourceSectionCount, section >= 0, section < sectionCount else {
            return false
        }
        return self.numberOfItems(inSection: section) == dataSource.collectionView(self, numberOfItemsInSection: section)
    }
}
