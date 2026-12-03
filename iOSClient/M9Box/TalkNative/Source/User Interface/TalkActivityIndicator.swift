//
// SPDX-FileCopyrightText: 2024 Nextcloud GmbH and Nextcloud contributors
// SPDX-License-Identifier: GPL-3.0-or-later
//

import UIKit

// M9: MDCActivityIndicator is the local shim (M9Shim/MDCActivityIndicator.swift); the upstream willMove debounce is not needed.
@objcMembers class TalkActivityIndicator: MDCActivityIndicator {}
