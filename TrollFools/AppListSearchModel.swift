//
//  AppListSearchModel.swift
//  TrollFools
//
//  Created by 82Flex on 3/8/25.
//

import Combine
import UIKit

final class AppListSearchModel: NSObject, ObservableObject {
    @Published var searchKeyword: String = ""
    @Published var searchScopeIndex: Int = 0

    weak var searchController: UISearchController?
    weak var forwardSearchBarDelegate: (any UISearchBarDelegate)?
    weak var attachedSearchBar: UISearchBar?
}

extension AppListSearchModel: UISearchBarDelegate, UISearchResultsUpdating {
    func updateSearchResults(for searchController: UISearchController) {
        searchKeyword = searchController.searchBar.text ?? ""
    }

    func searchBarShouldBeginEditing(_ searchBar: UISearchBar) -> Bool {
        forwardSearchBarDelegate?.searchBarShouldBeginEditing?(searchBar) ?? true
    }

    func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarTextDidBeginEditing?(searchBar)
    }

    func searchBarShouldEndEditing(_ searchBar: UISearchBar) -> Bool {
        forwardSearchBarDelegate?.searchBarShouldEndEditing?(searchBar) ?? true
    }

    func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarTextDidEndEditing?(searchBar)
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        forwardSearchBarDelegate?.searchBar?(searchBar, textDidChange: searchText)
    }

    func searchBar(_ searchBar: UISearchBar, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        forwardSearchBarDelegate?.searchBar?(searchBar, shouldChangeTextIn: range, replacementText: text) ?? true
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarSearchButtonClicked?(searchBar)
    }

    func searchBarBookmarkButtonClicked(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarBookmarkButtonClicked?(searchBar)
    }

    func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarCancelButtonClicked?(searchBar)
    }

    func searchBarResultsListButtonClicked(_ searchBar: UISearchBar) {
        forwardSearchBarDelegate?.searchBarResultsListButtonClicked?(searchBar)
    }

    func searchBar(_ searchBar: UISearchBar, selectedScopeButtonIndexDidChange selectedScope: Int) {
        searchScopeIndex = selectedScope
        forwardSearchBarDelegate?.searchBar?(searchBar, selectedScopeButtonIndexDidChange: selectedScope)
    }
}

// MARK: - Scope Bar Swipe

extension AppListSearchModel: UIGestureRecognizerDelegate {
    /// The system scope bar only reacts to taps on a segment. Attaching swipe gestures to the
    /// segmented control itself makes the whole strip draggable, padding and dividers included.
    ///
    /// Gestures are only attached once the control exists; if UIKit has not built it yet the
    /// call is a no-op rather than falling back to the whole search bar, which would swallow
    /// horizontal drags inside the text field.
    func attachScopeSwipeGestures(to searchBar: UISearchBar) {
        attachedSearchBar = searchBar

        guard let control = Self.segmentedControl(in: searchBar) else { return }
        let hasSwipe = control.gestureRecognizers?.contains { $0 is UISwipeGestureRecognizer } ?? false
        guard !hasSwipe else { return }

        for direction in [UISwipeGestureRecognizer.Direction.left, .right] {
            let gesture = UISwipeGestureRecognizer(target: self, action: #selector(handleScopeSwipe(_:)))
            gesture.direction = direction
            gesture.cancelsTouchesInView = false
            gesture.delegate = self
            control.addGestureRecognizer(gesture)
        }
    }

    func gestureRecognizer(
        _: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
    ) -> Bool {
        false
    }

    @objc private func handleScopeSwipe(_ gesture: UISwipeGestureRecognizer) {
        guard let searchBar = attachedSearchBar ?? searchController?.searchBar,
              let titles = searchBar.scopeButtonTitles, titles.count > 1
        else {
            return
        }

        let delta = gesture.direction == .left ? 1 : -1
        let next = min(max(searchBar.selectedScopeButtonIndex + delta, 0), titles.count - 1)
        guard next != searchBar.selectedScopeButtonIndex else { return }

        searchBar.selectedScopeButtonIndex = next
        searchScopeIndex = next
        UISelectionFeedbackGenerator().selectionChanged()
    }

    private static func segmentedControl(in view: UIView) -> UISegmentedControl? {
        if let control = view as? UISegmentedControl {
            return control
        }
        for subview in view.subviews {
            if let found = segmentedControl(in: subview) {
                return found
            }
        }
        return nil
    }
}
