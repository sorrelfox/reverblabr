// SPDX-FileCopyrightText: 2026 Reverblabr contributors
// SPDX-License-Identifier: MPL-2.0
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#pragma once

#include <cstdint>
#include <optional>

namespace rb::core
{

/// **Which rate a running session's blocks should be prepared for**, from
/// what its nodes say PipeWire runs at ([ADR-0008]).
///
/// The rate is the graph's, not the session's: WirePlumber, a device or
/// `clock.force-rate` decides it ([ADR-0002]). A node that finds the graph
/// running at a rate its blocks were not prepared for goes silent and says
/// so; the runtime prepares every block again at the new rate, off the audio
/// thread, and hands the nodes graphs made for it. That costs a short gap and
/// every block's history, so it is done once per real change:
///
/// - several nodes of one session (one for each segment a plugin cuts)
///   saying the same rate ask for one replan, not one each;
/// - a rate said again while it is already waiting asks for nothing more;
/// - a rate the blocks are already prepared for asks for nothing, and when
///   the graph has gone back to it before the replan came, the replan
///   prepares nothing either.
///
/// It holds only what is waiting; the rate the blocks are prepared for is
/// the runtime's, passed in. Engine thread only.
class RateFollower
{
public:
    /// The rate a session is prepared for when the graph has said nothing.
    static constexpr double kFallbackRate = 48000.0;
    /// The rates a block is ever asked to prepare for. Anything outside is a
    /// clock that has not said yet, or nonsense, and is not followed.
    static constexpr std::uint32_t kLowestRate = 8000;
    static constexpr std::uint32_t kHighestRate = 768000;

    /// Whether \a rate is one a session can be prepared for.
    [[nodiscard]] static constexpr bool usable(std::uint32_t rate) noexcept
    {
        return rate >= kLowestRate && rate <= kHighestRate;
    }

    /// The rate to prepare a session for as it starts, from what the
    /// clock settings say the graph runs at: \a graphRate, or 48 kHz when
    /// that is nothing or not usable. A guess the nodes correct if the
    /// driver runs at another rate after all.
    [[nodiscard]] static double startingRate(std::uint32_t graphRate) noexcept;

    /// A node says the graph runs at \a rate while the blocks are prepared
    /// for \a prepared. True when that is news and the session has to be
    /// planned again; false for a rate already prepared for or already
    /// waiting, and for one that is not usable.
    [[nodiscard]] bool heard(std::uint32_t rate, double prepared) noexcept;

    /// What the replan prepares for, and nothing when it need not prepare
    /// anything: the rate the nodes saw in their latest cycle, \a runningNow,
    /// when they have said one, else the rate that was heard; nothing when
    /// that is \a prepared. Forgets what was waiting either way.
    [[nodiscard]] std::optional<double> take(std::uint32_t runningNow, double prepared) noexcept;

    /// Forgets what was waiting, as the session stops.
    void clear() noexcept;

    /// The rate waiting for the next replan; nought when none is.
    [[nodiscard]] std::uint32_t waiting() const noexcept;

private:
    std::uint32_t m_waiting = 0;
};

} // namespace rb::core
