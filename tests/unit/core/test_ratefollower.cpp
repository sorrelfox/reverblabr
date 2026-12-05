// SPDX-FileCopyrightText: 2026 Reverblabr contributors
// SPDX-License-Identifier: MPL-2.0
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// When a running session is prepared again for the graph's rate: once per
// real change, however many nodes say it and however often.

#include "core/ratefollower.h"

#include <gtest/gtest.h>

using rb::core::RateFollower;

TEST(RateFollower, ASessionStartsAtTheRateTheClockSettingsSay)
{
    EXPECT_DOUBLE_EQ(RateFollower::startingRate(44100), 44100.0);
    EXPECT_DOUBLE_EQ(RateFollower::startingRate(96000), 96000.0);
    // Nothing said, or nonsense: 48 kHz until a node says otherwise.
    EXPECT_DOUBLE_EQ(RateFollower::startingRate(0), 48000.0);
    EXPECT_DOUBLE_EQ(RateFollower::startingRate(1), 48000.0);
    EXPECT_DOUBLE_EQ(RateFollower::startingRate(10'000'000), 48000.0);
}

TEST(RateFollower, ANewRateAsksForOneReplan)
{
    RateFollower follower;
    EXPECT_TRUE(follower.heard(44100, 48000.0));
    EXPECT_EQ(follower.waiting(), 44100U);
    const std::optional<double> rate = follower.take(44100, 48000.0);
    ASSERT_TRUE(rate.has_value());
    EXPECT_DOUBLE_EQ(*rate, 44100.0);
    EXPECT_EQ(follower.waiting(), 0U);
}

TEST(RateFollower, EverySegmentSayingTheSameRateIsStillOneReplan)
{
    RateFollower follower;
    // Three nodes of one session, each with its own timer.
    EXPECT_TRUE(follower.heard(44100, 48000.0));
    EXPECT_FALSE(follower.heard(44100, 48000.0));
    EXPECT_FALSE(follower.heard(44100, 48000.0));
    ASSERT_TRUE(follower.take(44100, 48000.0).has_value());
    // And once it has been prepared for, nothing more.
    EXPECT_FALSE(follower.heard(44100, 44100.0));
    EXPECT_FALSE(follower.take(44100, 44100.0).has_value());
}

TEST(RateFollower, TheRateAlreadyPreparedForAsksForNothing)
{
    RateFollower follower;
    EXPECT_FALSE(follower.heard(48000, 48000.0));
    EXPECT_EQ(follower.waiting(), 0U);
    EXPECT_FALSE(follower.take(48000, 48000.0).has_value());
    EXPECT_FALSE(follower.take(0, 48000.0).has_value());
}

TEST(RateFollower, AGraphThatWentBackBeforeTheReplanCostsNothing)
{
    RateFollower follower;
    ASSERT_TRUE(follower.heard(44100, 48000.0));
    // The nodes' latest cycle ran at 48 kHz again, which the blocks are
    // prepared for: nothing is made afresh.
    EXPECT_FALSE(follower.take(48000, 48000.0).has_value());
    EXPECT_EQ(follower.waiting(), 0U);
}

TEST(RateFollower, AGraphHeardGoingBackForgetsWhatWasWaiting)
{
    RateFollower follower;
    ASSERT_TRUE(follower.heard(44100, 48000.0));
    EXPECT_FALSE(follower.heard(48000, 48000.0));
    EXPECT_EQ(follower.waiting(), 0U);
    EXPECT_FALSE(follower.take(0, 48000.0).has_value());
}

TEST(RateFollower, TheReplanPreparesForTheLatestRateNotTheFirstHeard)
{
    RateFollower follower;
    ASSERT_TRUE(follower.heard(44100, 48000.0));
    // A second change before the replan: news, and the one that counts.
    EXPECT_TRUE(follower.heard(96000, 48000.0));
    EXPECT_EQ(follower.waiting(), 96000U);
    // The nodes' latest cycle is the truth when they have one.
    const std::optional<double> rate = follower.take(88200, 48000.0);
    ASSERT_TRUE(rate.has_value());
    EXPECT_DOUBLE_EQ(*rate, 88200.0);
}

TEST(RateFollower, WithoutACycleToGoByTheRateHeardIsUsed)
{
    RateFollower follower;
    ASSERT_TRUE(follower.heard(96000, 48000.0));
    const std::optional<double> rate = follower.take(0, 48000.0);
    ASSERT_TRUE(rate.has_value());
    EXPECT_DOUBLE_EQ(*rate, 96000.0);
}

TEST(RateFollower, ARateNoBlockCanBePreparedForIsNotFollowed)
{
    RateFollower follower;
    EXPECT_FALSE(follower.heard(0, 48000.0));
    EXPECT_FALSE(follower.heard(7999, 48000.0));
    EXPECT_FALSE(follower.heard(768001, 48000.0));
    EXPECT_EQ(follower.waiting(), 0U);
    EXPECT_FALSE(follower.take(1, 48000.0).has_value());
    EXPECT_TRUE(follower.heard(768000, 48000.0));
    EXPECT_TRUE(follower.heard(8000, 48000.0));
}

TEST(RateFollower, ASessionThatStopsForgetsWhatWasWaiting)
{
    RateFollower follower;
    ASSERT_TRUE(follower.heard(44100, 48000.0));
    follower.clear();
    EXPECT_EQ(follower.waiting(), 0U);
    EXPECT_FALSE(follower.take(0, 48000.0).has_value());
    // The same rate heard in the next run is news again.
    EXPECT_TRUE(follower.heard(44100, 48000.0));
}
