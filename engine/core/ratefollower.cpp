// SPDX-FileCopyrightText: 2026 Reverblabr contributors
// SPDX-License-Identifier: MPL-2.0
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "core/ratefollower.h"

#include <cmath>

namespace rb::core
{

namespace
{

/// Rates are whole numbers of frames a second; half a frame either way is
/// the same rate, as the node's own comparison has it.
[[nodiscard]] bool sameRate(double one, double other) noexcept
{
    return std::abs(one - other) < 0.5;
}

} // namespace

double RateFollower::startingRate(std::uint32_t graphRate) noexcept
{
    return usable(graphRate) ? static_cast<double>(graphRate) : kFallbackRate;
}

bool RateFollower::heard(std::uint32_t rate, double prepared) noexcept
{
    if (!usable(rate)) {
        return false;
    }
    if (sameRate(rate, prepared)) {
        // Back where the blocks are: whatever was waiting is out of date.
        m_waiting = 0;
        return false;
    }
    if (rate == m_waiting) {
        return false;
    }
    m_waiting = rate;
    return true;
}

std::optional<double> RateFollower::take(std::uint32_t runningNow, double prepared) noexcept
{
    const std::uint32_t wanted = usable(runningNow) ? runningNow : m_waiting;
    m_waiting = 0;
    if (!usable(wanted) || sameRate(wanted, prepared)) {
        return std::nullopt;
    }
    return static_cast<double>(wanted);
}

void RateFollower::clear() noexcept
{
    m_waiting = 0;
}

std::uint32_t RateFollower::waiting() const noexcept
{
    return m_waiting;
}

} // namespace rb::core
