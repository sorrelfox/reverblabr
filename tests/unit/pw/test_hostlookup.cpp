// SPDX-FileCopyrightText: 2026 Reverblabr contributors
// SPDX-License-Identifier: MPL-2.0
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Where the engine finds the plugin host and the model host. A build run
// where it stands may fall back on the hosts in its build tree; a package's
// build (RB_BUILD_TREE_HOSTS off) must not: its build folder is gone, or was
// a temporary folder any user could write to, so it names the installed
// host only. These run in the packages' own checks too.

#include "pw/pluginhostprocess.h"
#ifdef RB_HAVE_MODEL_BLOCK
#include "blocks/modelblock/modelhostlink.h"
#endif

#include <QFileInfo>
#include <QString>
#include <gtest/gtest.h>

#include <cstdlib>
#include <optional>
#include <string>

namespace
{

/// Sets or unsets an environment variable for one test, and puts it back.
class ScopedVariable
{
public:
    ScopedVariable(const char *name, const char *value)
        : m_name(name)
    {
        if (const char *old = std::getenv(name); old != nullptr) {
            m_old = old;
        }
        if (value != nullptr) {
            ::setenv(name, value, 1);
        } else {
            ::unsetenv(name);
        }
    }
    ~ScopedVariable()
    {
        if (m_old) {
            ::setenv(m_name, m_old->c_str(), 1);
        } else {
            ::unsetenv(m_name);
        }
    }
    ScopedVariable(const ScopedVariable &) = delete;
    ScopedVariable &operator=(const ScopedVariable &) = delete;

private:
    const char *m_name;
    std::optional<std::string> m_old;
};

/// What the lookup must answer with nothing set: the installed host, and in
/// a build that allows it the built one when none is installed.
QString expected(const QString &installed, [[maybe_unused]] const QString &built)
{
#if RB_TEST_BUILD_TREE_HOSTS
    if (!QFileInfo(installed).isExecutable()) {
        return built;
    }
#endif
    return installed;
}

} // namespace

TEST(HostLookup, PluginHostIsTheInstalledOneOrInADeveloperBuildTheBuilt)
{
    const ScopedVariable unset{"REVERBLABR_PLUGIN_HOST", nullptr};
    const QString installed = QStringLiteral(RB_TEST_PLUGIN_HOST_INSTALLED);
    const QString built = QStringLiteral(RB_TEST_PLUGIN_HOST_BUILT);
    EXPECT_EQ(rb::pw::defaultPluginHostProgram(), expected(installed, built));
}

TEST(HostLookup, PluginHostTheVariableNamesWins)
{
    const ScopedVariable chosen{"REVERBLABR_PLUGIN_HOST", "/somewhere/else/host"};
    EXPECT_EQ(rb::pw::defaultPluginHostProgram(), QStringLiteral("/somewhere/else/host"));
}

#ifdef RB_HAVE_MODEL_BLOCK
TEST(HostLookup, ModelHostIsTheInstalledOneOrInADeveloperBuildTheBuilt)
{
    const ScopedVariable unset{"REVERBLABR_MODEL_HOST", nullptr};
    const QString installed = QStringLiteral(RB_TEST_MODEL_HOST_INSTALLED);
    const QString built = QStringLiteral(RB_TEST_MODEL_HOST_BUILT);
    EXPECT_EQ(QString::fromStdString(rb::blocks::defaultModelHostProgram()), expected(installed, built));
}

TEST(HostLookup, ModelHostTheVariableNamesWins)
{
    const ScopedVariable chosen{"REVERBLABR_MODEL_HOST", "/somewhere/else/host"};
    EXPECT_EQ(rb::blocks::defaultModelHostProgram(), "/somewhere/else/host");
}
#endif
