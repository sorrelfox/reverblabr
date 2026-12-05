// SPDX-FileCopyrightText: 2026 Reverblabr contributors
// SPDX-License-Identifier: MPL-2.0
//
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import QtQuick.Shapes
import org.kde.kirigami as Kirigami
import org.kde.ki18n

// A Hearing Compensation block's settings.
//
// - **The ear**, Left or Right, first (EarChoice).
// - **The gain view:** gain against frequency. The soft, average and loud
//   curves and the ceiling, in the block's colour, with a handle on each band
//   of the curve being edited; the gain being applied now in each band (the
//   "now" line, from the telemetry's band values), moving between the soft
//   and loud curves; the sound behind; and the other ear's curve, faint,
//   when the session has a block for it.
// - **The levels view:** where the sound sits against the ear. The quietest
//   level heard and each band's ceiling, with the sound going in and the
//   sound coming out: the processed sound is seen rising into the
//   space between them.
// - **Numbers round the plot** (PlotAxes). What is drawn on another scale
//   than the axis says so under the plot: the sound behind the gains, and an
//   audiogram typed in dB HL on the levels view.
// - **A band's inspector:** its four settings, and its input/output curve
//   with the level it is at now.
// - **The audiogram**, and **Fit from audiogram**: one edit, one
//   undo. A band where the fit could not help is marked, with a pointer to
//   Frequency Lowering.
// - **The limits**, in a section of their own (LimitRow): raising one takes a
//   second step.
// - **Copy from the other ear**, and a **before/after** button that holds
//   the block off while it is pressed.
//
// **Hearing Compensation 64** has the same panel with control points
// in place of a handle a band: a handle on each point, dragged across to
// move it and up or down for the curve being edited; a double click, or
// Add Point, adds a point where the curves already are, so nothing changes
// until it is moved; the inspector shows the chosen point, and Remove Point
// takes it out. The 64 bands follow the curves through the points.
ColumnLayout {
    id: panel

    /// The block whose settings these are, set once the panel exists.
    property string blockId: ""
    /// The band the inspector shows, or -1; through points, the point.
    property int selected: -1
    /// The band or point a drag is moving, or -1.
    property int dragging: -1
    /// Which curve the handles move: "Soft", "Average", "Loud" or "Ceiling".
    property string editing: "Average"
    /// "gain" or "levels".
    property string view: "gain"
    /// What the last fit said about each band ({band, noResponse,
    /// beyondMaximum}), for the marks on the curve.
    property var lastFit: []
    /// Where a drag started, and how far from the handle's centre.
    property real pressedX: 0
    property real pressedY: 0
    property real grabOffset: 0
    property real grabOffsetX: 0

    /// Which block type this is the panel of: 16 bands, or 64 through points.
    property string typeId: "hearing.compensation16"
    readonly property bool throughPoints: bands.throughPoints
    readonly property var params: SessionModel.paramRevision >= 0 ? SessionModel.params(panel.blockId) : ({})
    readonly property color tint: AppColors.categoryTint(BlockPresentation.category(panel.typeId))
    readonly property real panelWidth: AppMetrics.followsSystem ? Kirigami.Units.gridUnit * 26 : 460

    /// The audiogram's level boxes: room for "−140" and the stepper, no more.
    readonly property real audiogramNumberWidth: Kirigami.Units.gridUnit * 6
    readonly property real grabRadius: Kirigami.Units.gridUnit

    readonly property string ear: panel.params.ear ?? "left"
    /// The channel a spectrum is asked for: the block's own ear.
    readonly property int earChannel: panel.ear === "right" ? 1 : 0

    /// **The other ear's block**: another of this type in the session, set
    /// for the other side. The first found, or nothing.
    readonly property string otherBlock: {
        if (SessionModel.revision < 0 || panel.blockId === "") {
            return "";
        }
        for (const id of SessionModel.blockIds) {
            if (id !== panel.blockId && SessionModel.blockType(id) === panel.typeId
                    && (SessionModel.param(id, "ear") ?? "left") !== panel.ear) {
                return id;
            }
        }
        return "";
    }
    readonly property var otherParams: panel.otherBlock !== "" && SessionModel.revision >= 0
        ? SessionModel.params(panel.otherBlock) : ({})

    // --- the limits ---

    /// What a copy from the other ear brings beside the bands.
    readonly property var limitParams: ["maximumGainDb", "limiterCeilingDb"]
    readonly property string frequencyAxisTitle: KI18n.i18nc("@label the axis of a graph across frequency", "Frequency, Hz")
    readonly property string decibelWord: KI18n.i18nc("@label unit of a change of level", "dB")
    readonly property string dbfsWord: KI18n.i18nc("@label unit of a level, 0 is full scale", "dBFS")
    /// Tone's tilt, where a block has it. It adds to the same gains as
    /// Loudness, so the line counts it.
    property real toneDb: Number(panel.params.toneDb ?? 0)
    /// How far the band that comes up the most may come up before it takes a
    /// second step. No source gives this figure; a listening round should.
    readonly property real liftLineDb: 10
    /// Where Loudness stops: the line, less what Tone adds to that band.
    readonly property real loudnessStop: panel.liftLineDb - (bands.liftOffsetDb(0, panel.toneDb))

    function liftText(db: real): string {
        return KI18n.i18nc("@item a gain in decibels", "%1 dB", (db > 0 ? "+" : "") + Math.round(db));
    }

    // --- live ---

    /// The band values the block publishes while analysed: each band's
    /// gain now, then its level.
    readonly property var bandValues: Meters.frame >= 0 ? Meters.bandValues(panel.blockId) : []
    readonly property bool live: panel.bandValues.length >= 2 * bands.count
    readonly property var nowGains: panel.live ? panel.bandValues.slice(0, bands.count) : []
    readonly property var nowLevels: panel.live ? panel.bandValues.slice(bands.count, 2 * bands.count) : []
    readonly property var spectrum: Meters.frame >= 0 ? Meters.spectrum(panel.blockId) : []
    readonly property var inputSpectrum: Meters.frame >= 0 ? Meters.inputSpectrum(panel.blockId) : []

    // --- axes ---

    readonly property real lowestHz: 80
    readonly property real highestHz: 18000
    readonly property real topDb: 60
    readonly property real bottomDb: -20
    /// The levels view's scale, and the spectrum's behind the gains.
    readonly property real loudestDbfs: 0
    readonly property real quietestDbfs: -100

    /// The parts a test drives, as a person would.
    readonly property alias bands: bands
    readonly property alias otherBands: otherBands
    readonly property alias plotArea: plotArea
    readonly property alias plotAxes: plotAxes
    readonly property alias bandCurveAxes: bandCurveAxes
    readonly property alias ceilingNote: ceilingNote
    readonly property alias levelsNote: levelsWords
    readonly property alias gainNote: gainWords
    readonly property alias soundBehindShape: soundBehind
    readonly property alias thresholdLine: thresholdPolyline
    readonly property alias nowLine: nowPolyline
    readonly property alias averageLine: averagePolyline
    readonly property alias otherLine: otherPolyline
    readonly property alias fitButton: fitControl
    readonly property alias copyButton: copyControl
    readonly property alias beforeButton: beforeControl
    readonly property alias fitMessage: fitWords
    readonly property alias handles: handleRepeater
    readonly property alias audiogramSection: audiogramSection
    readonly property alias bandCurve: bandCurvePolyline
    readonly property alias bandCurveArea: bandCurveArea
    readonly property alias bandCurveDot: bandCurveDot
    readonly property alias addButton: addControl
    readonly property alias removeButton: removeControl
    readonly property alias pointsFullNote: pointsFullWords
    readonly property alias limits: limitsSection
    readonly property alias loudnessLimit: loudnessRow
    readonly property alias mostGainLimit: mostGainRow
    readonly property alias outputCeilingLimit: outputCeilingRow
    readonly property alias limitActingLine: limitActing
    readonly property alias copyDialog: copyAsk
    readonly property alias earChoice: earControl

    spacing: Kirigami.Units.largeSpacing

    onBlockIdChanged: {
        panel.selected = -1;
        panel.lastFit = [];
        panel.askForSpectrum();
    }
    onEarChannelChanged: panel.askForSpectrum()
    onVisibleChanged: panel.askForSpectrum()
    Component.onCompleted: panel.askForSpectrum()
    Component.onDestruction: {
        panel.letGoOfSpectrum();
    }

    HearingBands {
        id: bands

        params: panel.params
        typeId: panel.typeId
    }

    HearingBands {
        id: otherBands

        params: panel.otherParams
        typeId: panel.typeId
    }

    // How a frequency is written short, as on a tile.
    FrequencyMoveWords {
        id: numberWords
    }

    /// Asks for this block's band values and spectra while the panel is
    /// shown, of the block's own ear, and lets go while it is not.
    function askForSpectrum() {
        if (panel.visible && panel.blockId !== "") {
            Meters.analyse(panel.blockId, panel.earChannel);
        } else {
            panel.letGoOfSpectrum();
        }
    }

    function letGoOfSpectrum() {
        if (panel.blockId !== "" && Meters.analysed() === panel.blockId) {
            Meters.analyse("");
        }
    }

    // --- coordinates ---

    function xOfHz(hz: real): real {
        const at = Math.log(Math.max(hz, panel.lowestHz) / panel.lowestHz) / Math.log(panel.highestHz / panel.lowestHz);
        return plotArea.width * Math.max(0, Math.min(1, at));
    }

    function yOfGain(db: real): real {
        const clamped = Math.max(panel.bottomDb, Math.min(panel.topDb, db));
        return plotArea.height * (panel.topDb - clamped) / (panel.topDb - panel.bottomDb);
    }

    function gainAtY(y: real): real {
        return panel.topDb - y / plotArea.height * (panel.topDb - panel.bottomDb);
    }

    function hzAtX(x: real): real {
        return panel.lowestHz * Math.pow(panel.highestHz / panel.lowestHz, Math.max(0, Math.min(1, x / plotArea.width)));
    }

    function yOfLevel(dbfs: real): real {
        const clamped = Math.max(panel.quietestDbfs, Math.min(panel.loudestDbfs, dbfs));
        return plotArea.height * (panel.loudestDbfs - clamped) / (panel.loudestDbfs - panel.quietestDbfs);
    }

    /// A band setting as the gain view draws it: the gains as they are, the
    /// ceiling as the most gain a loud sound may have under it.
    function drawnGain(band: int, which: string): real {
        return panel.asDrawn(bands.value(band, which), which);
    }

    /// A control point's setting, drawn the same way.
    function drawnPointGain(point: int, which: string): real {
        return panel.asDrawn(bands.pointValue(point, which), which);
    }

    function asDrawn(setting: real, which: string): real {
        return which === "Ceiling" ? bands.ceilingDbfs(setting) - (bands.averageInputDbfs + bands.levelStepDb) : setting;
    }

    /// The setting a gain at \a y stands for, on the curve being edited.
    function settingAtY(which: string, y: real): real {
        const db = panel.gainAtY(y);
        if (which === "Ceiling") {
            const ceiling = db + bands.averageInputDbfs + bands.levelStepDb + bands.listeningOffsetDb;
            return Math.round(Math.max(40, Math.min(140, ceiling)) * 10) / 10;
        }
        return Math.round(Math.max(-30, Math.min(60, db)) * 10) / 10;
    }

    function line(source: var, which: string): var {
        const points = [];
        if (plotArea.width <= 0) {
            return points;
        }
        for (let band = 0; band < source.count; ++band) {
            const db = which === "Ceiling"
                ? source.ceilingDbfs(source.value(band, "Ceiling")) - (source.averageInputDbfs + source.levelStepDb)
                : source.value(band, which);
            points.push(Qt.point(panel.xOfHz(source.centresHz[band]), panel.yOfGain(db)));
        }
        return points;
    }

    /// The "now" line: the gain each band applies at this moment.
    readonly property var nowPoints: {
        const points = [];
        if (plotArea.width <= 0) {
            return points;
        }
        for (let band = 0; band < panel.nowGains.length; ++band) {
            points.push(Qt.point(panel.xOfHz(bands.centresHz[band]), panel.yOfGain(panel.nowGains[band])));
        }
        return points;
    }

    /// A spectrum (Meters' bands, dB) as a closed area on the levels scale.
    function spectrumPoints(levels: var, closed: bool): var {
        const hz = Meters.spectrumBandsHz();
        const points = [];
        if (plotArea.width <= 0 || levels.length === 0 || hz.length !== levels.length) {
            return points;
        }
        if (closed) {
            points.push(Qt.point(panel.xOfHz(hz[0]), plotArea.height));
        }
        for (let band = 0; band < levels.length; ++band) {
            points.push(Qt.point(panel.xOfHz(hz[band]), panel.yOfLevel(levels[band])));
        }
        if (closed) {
            points.push(Qt.point(panel.xOfHz(hz[hz.length - 1]), plotArea.height));
        }
        return points;
    }

    // --- the audiogram and the ceilings ---

    /// The audiogram's frequencies, the block's own (dsp::kAudiogramFrequenciesHz):
    /// the eleven an audiogram usually shows, then the four an extended one adds.
    readonly property var audiogramHz: [125, 250, 500, 750, 1000, 1500, 2000, 3000, 4000, 6000, 8000,
                                        10000, 12500, 14000, 16000]
    /// What may be found at each frequency, in the order the lists offer it.
    readonly property var audiogramMarks: ["none", "heard", "noResponse"]
    /// The block's ear, as a screen reader is told it.
    readonly property string earText: panel.ear === "right"
        ? KI18n.i18nc("@info the block works on the right ear", "right ear")
        : KI18n.i18nc("@info the block works on the left ear", "left ear")
    readonly property bool audiogramInDbfs: (panel.params.audiogramUnit ?? "dbHl") === "dbFs"

    /// The quietest level heard at each measured point, in dBFS of a band.
    readonly property var thresholdPoints: {
        const points = [];
        if (plotArea.width <= 0) {
            return points;
        }
        for (const hz of panel.audiogramHz) {
            const mark = panel.params["audiogram" + hz] ?? "none";
            if (mark === "none") {
                continue;
            }
            const level = panel.params["audiogram" + hz + "Db"] ?? 0;
            const dbfs = panel.audiogramInDbfs ? level : level - bands.listeningOffsetDb;
            points.push(Qt.point(panel.xOfHz(hz), panel.yOfLevel(dbfs)));
        }
        return points;
    }


    /// Which bands' ceilings can be drawn, as runs of neighbouring bands
    /// (lists of points). **A ceiling above 0 dBFS has no place on this
    /// scale**: no digital level reaches it, so it holds nothing back
    /// (ceilingText says "no limit"), and pinned to the top it read as a level
    /// of 0 dBFS. Those bands are left out and ceilingNote says so.
    readonly property var ceilingRuns: {
        const runs = [];
        if (plotArea.width <= 0) {
            return runs;
        }
        let run = null;
        for (let band = 0; band < bands.count; ++band) {
            const dbfs = bands.ceilingDbfs(bands.value(band, "Ceiling"));
            if (dbfs > panel.loudestDbfs) {
                run = null;
                continue;
            }
            if (run === null) {
                run = [];
                runs.push(run);
            }
            // Inside the edge: a line on the plot's top is half cut away.
            run.push(Qt.point(panel.xOfHz(bands.centresHz[band]), Math.max(1, panel.yOfLevel(dbfs))));
        }
        return runs;
    }
    readonly property int ceilingsOffScale: {
        let above = bands.count;
        for (const run of panel.ceilingRuns) {
            above -= run.length;
        }
        return above;
    }
    /// The runs as a path. A band alone, with nothing either side, is a short
    /// dash, since a line of one point draws nothing.
    readonly property string ceilingPath: panel.ceilingRuns.map(run => {
        const first = run.length > 1 ? run[0] : Qt.point(run[0].x - 4, run[0].y);
        const rest = run.length > 1 ? run.slice(1) : [Qt.point(run[0].x + 4, run[0].y)];
        return "M " + first.x + " " + first.y + rest.map(point => " L " + point.x + " " + point.y).join("");
    }).join(" ")

    /// What the audiogram's line on the levels view is. Typed in dB HL it is
    /// drawn 85 dB lower, the listening scale's offset, which is no measure
    /// of this system, so the dBFS axis must not pass for a calibration.
    readonly property string levelsAudiogramWords: {
        if (panel.thresholdPoints.length === 0) {
            return "";
        }
        return panel.audiogramInDbfs
            ? KI18n.i18nc("@info under the levels view of a block, an audiogram typed in dBFS",
                          "Dark line: the quietest level heard, from the audiogram.")
            : KI18n.i18nc("@info under the levels view of a block, an audiogram typed in dB HL, '85 dB'",
                          "Dark line: the quietest level heard, from the audiogram, drawn %1 dB below what was typed. That is a fixed figure, not a measure of your sound system.",
                          bands.listeningOffsetDb);
    }

    /// What the gain view has to say when the sound is behind its curves,
    /// which the gain axis does not measure.
    readonly property bool soundBehindGains: panel.view === "gain" && panel.spectrum.length > 0

    /// What the levels view has to say about the sound, under the plot.
    readonly property string levelsLiveWords: {
        if (Meters.frame < 0 || !Meters.live) {
            return KI18n.i18nc("@info the levels view of a block, while its session is stopped",
                               "The sound is drawn while the session runs.");
        }
        return Meters.analysed() === panel.blockId ? ""
            : KI18n.i18nc("@info the levels view of a block, while another block's card is analysed",
                          "Not showing live sound: another card has it.");
    }

    // --- editing ---

    /// What the handles stand for: every band, or the points that are on.
    readonly property var handleIndices: {
        if (panel.throughPoints) {
            return bands.placed;
        }
        const all = [];
        for (let band = 0; band < bands.count; ++band) {
            all.push(band);
        }
        return all;
    }

    /// Where the handle of band (or point) \a index is.
    function handlePoint(index: int): point {
        if (panel.throughPoints) {
            return Qt.point(panel.xOfHz(bands.pointValue(index, "Hz")),
                            panel.yOfGain(panel.drawnPointGain(index, panel.editing)));
        }
        return Qt.point(panel.xOfHz(bands.centresHz[index]), panel.yOfGain(panel.drawnGain(index, panel.editing)));
    }

    /// The band or point whose handle is under (\a x, \a y), or -1.
    function bandAt(x: real, y: real): int {
        let nearest = -1;
        let distance = panel.grabRadius;
        for (const index of panel.handleIndices) {
            const point = panel.handlePoint(index);
            const away = Math.hypot(point.x - x, point.y - y);
            if (away <= distance) {
                distance = away;
                nearest = index;
            }
        }
        return nearest;
    }

    /// The id of the setting a drag of \a index moves up and down.
    function editedParamId(index: int): string {
        return panel.throughPoints ? bands.pointParamId(index, panel.editing) : bands.paramId(index, panel.editing);
    }

    /// A frequency a point may be at, from where it is dragged to.
    function pointHzAtX(x: real): real {
        return Math.round(Math.max(100, Math.min(16000, panel.hzAtX(x))));
    }

    function dragTo(index: int, x: real, y: real) {
        if (y !== panel.pressedY) {
            SessionModel.setParam(panel.blockId, panel.editedParamId(index),
                                  panel.settingAtY(panel.editing, y - panel.grabOffset), true);
        }
        // A point moves across too: its frequency.
        if (panel.throughPoints && x !== panel.pressedX) {
            SessionModel.setParam(panel.blockId, bands.pointParamId(index, "Hz"),
                                  panel.pointHzAtX(x - panel.grabOffsetX), true);
        }
    }

    function endDrag() {
        if (panel.dragging >= 0) {
            SessionModel.commitParam(panel.blockId, panel.editedParamId(panel.dragging));
            if (panel.throughPoints) {
                SessionModel.commitParam(panel.blockId, bands.pointParamId(panel.dragging, "Hz"));
            }
        }
        panel.dragging = -1;
    }

    /// **A new point where the curves already are**, at \a hz: the
    /// first point that is off, switched on with the four settings the
    /// curves have there, as one edit, so nothing changes until it is
    /// moved. Nothing when every point is on. The point, or -1.
    function addPoint(hz: real): int {
        const free = bands.points.find(point => !point.on);
        if (free === undefined) {
            return -1;
        }
        // The settings at hz, from the curves through the points that are on.
        // The first of any on the same frequency, as the block has it.
        const sorted = bands.points.filter(point => point.on).sort((a, b) => a.hz - b.hz || a.index - b.index);
        const on = sorted.filter((point, at) => at === 0 || point.hz > sorted[at - 1].hz);
        const changes = [[bands.pointParamId(free.index, "On"), true],
                         [bands.pointParamId(free.index, "Hz"), Math.round(hz)]];
        for (const which of bands.settings) {
            const key = which.toLowerCase();
            let value = key === "ceiling" ? bands.defaultCeilingDb : 0;
            if (on.length > 0) {
                value = bands.curveThrough(on.map(point => Math.log(point.hz)), on.map(point => point[key]))(Math.log(hz));
            }
            changes.push([bands.pointParamId(free.index, which), Math.round(value * 10) / 10]);
        }
        SessionModel.setParams(panel.blockId, changes);
        panel.selected = free.index;
        return free.index;
    }

    /// **Where Add Point puts a point**: the middle, in octaves, of the widest
    /// gap between the points, the lowest of equal gaps, which spreads a row
    /// of presses across the curve. With fewer than two points there are no
    /// gaps, so the ends of the block's range count.
    function hzForNewPoint(): real {
        const placed = bands.placed.map(point => bands.pointValue(point, "Hz"));
        const edges = placed.length >= 2 ? placed : [bands.lowestHz].concat(placed, [bands.highestHz]);
        let widest = -1;
        let hz = bands.lowestHz;
        for (let edge = 0; edge + 1 < edges.length; ++edge) {
            const gap = Math.log(edges[edge + 1] / edges[edge]);
            if (gap > widest + 1e-9) {
                widest = gap;
                hz = Math.sqrt(edges[edge] * edges[edge + 1]);
            }
        }
        return Math.round(hz);
    }

    /// Takes the chosen point out: switched off, its settings kept.
    function removePoint(point: int) {
        if (point >= 0) {
            SessionModel.setParam(panel.blockId, bands.pointParamId(point, "On"), false);
            panel.selected = -1;
        }
    }

    /// Fit from audiogram: one edit, and the marks it leaves.
    function fit() {
        panel.lastFit = SessionModel.fitFromAudiogram(panel.blockId);
    }

    /// Where the last fit could not help, in hertz: a band's centre, or a
    /// point's place.
    readonly property var unhelped: panel.lastFit.filter(result => result.noResponse || result.beyondMaximum)
                                                   .map(result => result.hz ?? bands.centresHz[result.band])

    /// Every band setting of the other ear's block, as one edit.
    function copyFromOtherEar() {
        if (panel.otherBlock === "") {
            return;
        }
        const changes = [];
        if (panel.throughPoints) {
            // Every point, placed or not, as the other ear has it.
            for (const point of otherBands.points) {
                changes.push([bands.pointParamId(point.index, "On"), point.on]);
                changes.push([bands.pointParamId(point.index, "Hz"), point.hz]);
                for (const which of bands.settings) {
                    changes.push([bands.pointParamId(point.index, which), point[which.toLowerCase()]]);
                }
            }
        } else {
            for (let band = 0; band < bands.count; ++band) {
                for (const which of bands.settings) {
                    changes.push([bands.paramId(band, which), otherBands.value(band, which)]);
                }
            }
        }
        for (const paramId of panel.limitParams) {
            const descriptor = BlockCatalogue.describeParam(panel.typeId, paramId);
            changes.push([paramId, panel.otherParams[paramId] ?? descriptor.default]);
        }
        SessionModel.setParams(panel.blockId, changes);
    }

    /// Whether a copy would raise a limit of this ear.
    function copyRaisesALimit(): bool {
        return panel.limitParams.some(paramId => {
            const descriptor = BlockCatalogue.describeParam(panel.typeId, paramId);
            return (panel.otherParams[paramId] ?? descriptor.default) > (panel.params[paramId] ?? descriptor.default);
        });
    }

    /// The copy, once a person has said yes to what it raises.
    function askBeforeCopying() {
        if (panel.copyRaisesALimit()) {
            copyAsk.open();
        } else {
            panel.copyFromOtherEar();
        }
    }

    // B, wherever the focus is in the card (HoldForBefore).
    Keys.onPressed: event => {
        event.accepted = beforeControl.keyDown(event);
    }
    Keys.onReleased: event => {
        event.accepted = beforeControl.keyUp(event);
    }

    function gainText(db: real): string {
        return KI18n.i18nc("@item a gain in decibels", "%1 dB", (db > 0 ? "+" : "") + db.toFixed(1));
    }

    /// A frequency to a tenth of a kilohertz: "750 Hz", "1.5 kHz", and from
    /// 10 kHz up without the tenth when it is nought, "16 kHz", but with it
    /// when it is not, "12.5 kHz", which an audiogram has a point at.
    function hzText(hz: real): string {
        if (hz < 1000) {
            return KI18n.i18nc("@item a frequency in hertz", "%1 Hz", Math.round(hz));
        }
        const tenths = Math.round(hz / 100);
        return KI18n.i18nc("@item a frequency in kilohertz", "%1 kHz",
                           (tenths / 10).toFixed(hz >= 10000 && tenths % 10 === 0 ? 0 : 1));
    }

    /// A number on an axis: a true minus, and a plus on a gain above 0.
    function axisNumber(value: real): string {
        const digits = Math.abs(value).toLocaleString(Qt.locale(), 'f', 0);
        return value < 0 ? "\u2212" + digits : (value > 0 && plotAxes.gains ? "+" : "") + digits;
    }

    /// The words of an input/output axis.
    function bandAxisNumber(value: real): string {
        const digits = Math.abs(value).toLocaleString(Qt.locale(), 'f', 0);
        return value < 0 ? "\u2212" + digits : digits;
    }

    function viewName(which: string): string {
        return which === "levels" ? KI18n.i18nc("@option:radio a view of levels against frequency", "Levels")
                                  : KI18n.i18nc("@option:radio a view of gain against frequency", "Gain");
    }

    function settingName(which: string): string {
        switch (which) {
        case "Soft":
            return KI18n.i18nc("@option:radio the gain for soft sound", "Soft");
        case "Average":
            return KI18n.i18nc("@option:radio the gain for sound of average loudness", "Average");
        case "Loud":
            return KI18n.i18nc("@option:radio the gain for loud sound", "Loud");
        default:
            return KI18n.i18nc("@option:radio the highest level a band may put out", "Ceiling");
        }
    }

    /// A band or point setting's name in the inspector: a point's
    /// frequency, or one of the four settings.
    function fieldName(which: string): string {
        if (which === "Hz") {
            return KI18n.i18nc("@label where a control point is", "Frequency");
        }
        return panel.settingName(which);
    }

    InfoLine {
        Layout.fillWidth: true
        text: KI18n.i18nc("@info what a Hearing Compensation block does",
                          "Lifts soft sound for one ear, band by band, and holds loud sound under a ceiling.")
    }

    EarChoice {
        id: earControl

        Layout.fillWidth: true
        blockId: panel.blockId
        typeId: panel.typeId
    }

    // --- which view, which curve, before/after ---

    // **One row that gives way, never two**: in a narrow card the
    // choice and the button shrink, their words eliding, rather than the
    // row folding onto a second line — which would move the plot under
    // somebody's pointer as the card is resized.
    RowLayout {
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        SegmentedFrame {
            QQC2.ButtonGroup {
                id: viewGroup
            }

            Repeater {
                model: ["gain", "levels"]

                delegate: SegmentedChoice {
                    required property var modelData

                    text: panel.viewName(modelData)
                    checked: panel.view === modelData
                    QQC2.ButtonGroup.group: viewGroup
                    onClicked: panel.view = modelData
                }
            }
        }

        Item {
            Layout.fillWidth: true
        }

        HoldForBefore {
            id: beforeControl

            blockId: panel.blockId
            // Down to its icon in a narrow card; its words are its name.
            // Filling up to its own width, so the row can shrink it.
            Layout.fillWidth: true
            Layout.minimumWidth: implicitHeight
            Layout.maximumWidth: implicitWidth
            Layout.preferredWidth: implicitWidth
        }
    }

    SegmentedFrame {
        visible: panel.view === "gain"

        QQC2.ButtonGroup {
            id: editingGroup
        }

        Repeater {
            model: bands.settings

            delegate: SegmentedChoice {
                required property var modelData

                text: panel.settingName(modelData)
                checked: panel.editing === modelData
                QQC2.ButtonGroup.group: editingGroup
                onClicked: panel.editing = modelData
            }
        }
    }

    // --- the plot ---

    Item {
        id: plotFrame

        Layout.fillWidth: true
        Layout.preferredHeight: Kirigami.Units.gridUnit * 11 + plotAxes.topGutter + plotAxes.bottomGutter

        PlotAxes {
            id: plotAxes

            readonly property bool gains: panel.view === "gain"

            anchors.fill: parent
            plot: plotArea
            xOf: hz => panel.xOfHz(hz)
            yOf: plotAxes.gains ? db => panel.yOfGain(db) : dbfs => panel.yOfLevel(dbfs)
            xText: hz => numberWords.shortHz(hz)
            yText: value => panel.axisNumber(value)
            xTicks: [125, 250, 500, 1000, 2000, 4000, 8000, 16000]
            yTicks: plotAxes.gains ? [-20, 0, 20, 40, 60] : [-100, -80, -60, -40, -20, 0]
            yLines: plotAxes.gains ? [-10, 10, 30, 50] : []
            heavyY: plotAxes.gains ? 0 : null
            xTitle: panel.frequencyAxisTitle
            yTitle: plotAxes.gains ? KI18n.i18nc("@label the axis of a graph of gain", "Gain, dB")
                                   : KI18n.i18nc("@label the axis of a graph of level, 0 is full scale", "Level, dBFS")
            widestYText: panel.axisNumber(-100)
        }

        Item {
            id: plotArea

            x: plotAxes.leftGutter
            y: plotAxes.topGutter
            width: plotFrame.width - plotAxes.leftGutter - plotAxes.rightGutter
            height: plotFrame.height - plotAxes.topGutter - plotAxes.bottomGutter
            clip: true

            // The sound behind the gains, on a scale of its own.
            Shape {
                id: soundBehind

                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                visible: panel.soundBehindGains

                ShapePath {
                    strokeColor: Qt.rgba(AppColors.muted.r, AppColors.muted.g, AppColors.muted.b, 0.5)
                    strokeWidth: 1
                    fillColor: Qt.rgba(AppColors.muted.r, AppColors.muted.g, AppColors.muted.b, 0.22)

                    PathPolyline {
                        path: panel.view === "gain" ? panel.spectrumPoints(panel.spectrum, true) : []
                    }
                }
            }

            // The gain view's curves.
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                visible: panel.view === "gain"

                ShapePath {
                    strokeColor: Qt.rgba(AppColors.muted.r, AppColors.muted.g, AppColors.muted.b, 0.7)
                    strokeWidth: 1
                    strokeStyle: ShapePath.DashLine
                    fillColor: "transparent"

                    PathPolyline {
                        id: otherPolyline

                        path: panel.otherBlock !== "" ? panel.line(otherBands, "Average") : []
                    }
                }

                ShapePath {
                    strokeColor: Qt.rgba(panel.tint.r, panel.tint.g, panel.tint.b, 0.45)
                    strokeWidth: 1.5
                    fillColor: "transparent"

                    PathPolyline {
                        path: panel.line(bands, "Soft")
                    }
                }

                ShapePath {
                    strokeColor: Qt.rgba(panel.tint.r, panel.tint.g, panel.tint.b, 0.7)
                    strokeWidth: 1.5
                    fillColor: "transparent"

                    PathPolyline {
                        path: panel.line(bands, "Loud")
                    }
                }

                ShapePath {
                    strokeColor: Qt.rgba(panel.tint.r, panel.tint.g, panel.tint.b, 0.6)
                    strokeWidth: 1
                    strokeStyle: ShapePath.DashLine
                    fillColor: "transparent"

                    PathPolyline {
                        path: panel.line(bands, "Ceiling")
                    }
                }

                ShapePath {
                    strokeColor: panel.tint
                    strokeWidth: 2
                    fillColor: "transparent"
                    joinStyle: ShapePath.RoundJoin
                    capStyle: ShapePath.RoundCap

                    PathPolyline {
                        id: averagePolyline

                        path: panel.line(bands, "Average")
                    }
                }

                // Now: the gain each band is applying at this moment.
                ShapePath {
                    strokeColor: AppColors.text
                    strokeWidth: 2
                    fillColor: "transparent"
                    joinStyle: ShapePath.RoundJoin

                    PathPolyline {
                        id: nowPolyline

                        path: panel.nowPoints
                    }
                }
            }

            // The levels view: the ear, and the sound in and out.
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                visible: panel.view === "levels"

                ShapePath {
                    strokeColor: Qt.rgba(AppColors.muted.r, AppColors.muted.g, AppColors.muted.b, 0.6)
                    strokeWidth: 1
                    fillColor: Qt.rgba(AppColors.muted.r, AppColors.muted.g, AppColors.muted.b, 0.15)

                    PathPolyline {
                        path: panel.view === "levels" ? panel.spectrumPoints(panel.inputSpectrum, true) : []
                    }
                }

                ShapePath {
                    strokeColor: panel.tint
                    strokeWidth: 1.5
                    fillColor: "transparent"

                    PathPolyline {
                        path: panel.view === "levels" ? panel.spectrumPoints(panel.spectrum, false) : []
                    }
                }

                ShapePath {
                    strokeColor: AppColors.text
                    strokeWidth: 2
                    fillColor: "transparent"

                    PathPolyline {
                        id: thresholdPolyline

                        path: panel.thresholdPoints
                    }
                }

                ShapePath {
                    strokeColor: panel.tint
                    strokeWidth: 1.5
                    strokeStyle: ShapePath.DashLine
                    fillColor: "transparent"

                    PathSvg {
                        id: ceilingLine

                        path: panel.ceilingPath
                    }
                }
            }

            // **What the dashed line is, and where it went**: words on the plot,
            // below the top line, on the well so a spectrum does not run through
            // them.
            Rectangle {
                id: ceilingNote

                readonly property var lastRun: panel.ceilingRuns.length > 0
                    ? panel.ceilingRuns[panel.ceilingRuns.length - 1] : []
                readonly property real lineY: ceilingNote.lastRun.length > 0
                    ? ceilingNote.lastRun[ceilingNote.lastRun.length - 1].y : 0
                readonly property string words: {
                    if (panel.ceilingsOffScale === 0) {
                        return KI18n.i18nc("@label the dashed line on the levels view", "Ceiling");
                    }
                    return panel.ceilingsOffScale === bands.count
                        ? KI18n.i18nc("@info no band's ceiling is on the levels view's scale",
                                      "Ceiling above 0 dBFS: no limit")
                        : KI18n.i18ncp("@info bands whose ceiling is above the levels view's scale",
                                       "Ceiling: no limit in %1 band",
                                       "Ceiling: no limit in %1 bands",
                                       panel.ceilingsOffScale);
                }

                visible: panel.view === "levels"
                anchors.right: parent.right
                anchors.rightMargin: Kirigami.Units.smallSpacing
                y: Math.min(plotArea.height - height, ceilingNote.lineY + Kirigami.Units.smallSpacing)
                width: Math.min(ceilingWords.implicitWidth, plotArea.width - 2 * Kirigami.Units.smallSpacing)
                height: ceilingWords.implicitHeight
                // Thin enough that a line it lies over can still be followed.
                color: Qt.alpha(AppColors.well, 0.7)
                radius: AppMetrics.troughRadius

                QQC2.Label {
                    id: ceilingWords

                    anchors.fill: parent
                    text: ceilingNote.words
                    elide: Text.ElideRight
                    font: AppFonts.small
                    color: AppColors.text
                }
            }

            // A band the fit could not help: more gain is unlikely to.
            Repeater {
                model: panel.view === "gain" ? panel.unhelped : []

                delegate: Kirigami.Icon {
                    required property var modelData

                    x: panel.xOfHz(modelData) - width / 2
                    y: Kirigami.Units.smallSpacing
                    width: Kirigami.Units.iconSizes.small
                    height: width
                    source: "data-warning"
                }
            }

            Repeater {
                id: handleRepeater

                model: panel.view === "gain" ? panel.handleIndices : []

                delegate: Rectangle {
                    id: handle

                    /// The band, or the point, this is the handle of.
                    required property var modelData
                    readonly property int index: handle.modelData

                    readonly property bool chosen: handle.index === panel.selected
                    readonly property point at: plotArea.width > 0 ? panel.handlePoint(handle.index) : Qt.point(0, 0)

                    x: handle.at.x - width / 2
                    y: handle.at.y - height / 2
                    width: handle.chosen ? 12 : 8
                    height: width
                    radius: width / 2
                    color: panel.tint
                    border.width: handle.chosen ? 2 : 1
                    border.color: handle.chosen ? AppColors.text : panel.tint

                    Accessible.role: Accessible.Indicator
                    Accessible.name: KI18n.i18nc("@info a band's handle, 'Average at 1.0 kHz: +12.0 dB'", "%1 at %2: %3",
                                                 panel.settingName(panel.editing),
                                                 panel.hzText(panel.throughPoints ? bands.pointValue(handle.index, "Hz")
                                                                                  : bands.centresHz[handle.index]),
                                                 panel.editing === "Ceiling"
                                                 ? bands.ceilingText(panel.throughPoints
                                                                     ? bands.pointValue(handle.index, "Ceiling")
                                                                     : bands.value(handle.index, "Ceiling"))
                                                 : panel.gainText(panel.throughPoints
                                                                  ? panel.drawnPointGain(handle.index, panel.editing)
                                                                  : panel.drawnGain(handle.index, panel.editing)))
                }
            }

            MouseArea {
                anchors.fill: parent
                enabled: panel.view === "gain"
                acceptedButtons: Qt.LeftButton
                preventStealing: true

                onPressed: mouse => {
                    const band = panel.bandAt(mouse.x, mouse.y);
                    if (band < 0) {
                        // Through points, a double click in the open adds one.
                        mouse.accepted = panel.throughPoints;
                        return;
                    }
                    panel.pressedX = mouse.x;
                    panel.pressedY = mouse.y;
                    panel.grabOffset = mouse.y - panel.handlePoint(band).y;
                    panel.grabOffsetX = mouse.x - panel.handlePoint(band).x;
                    panel.selected = band;
                    panel.dragging = band;
                }
                onDoubleClicked: mouse => {
                    if (panel.throughPoints && panel.bandAt(mouse.x, mouse.y) < 0) {
                        panel.addPoint(panel.pointHzAtX(mouse.x));
                    }
                }
                onPositionChanged: mouse => {
                    if (panel.dragging >= 0) {
                        panel.dragTo(panel.dragging, mouse.x, mouse.y);
                    }
                }
                onReleased: panel.endDrag()
                onCanceled: panel.endDrag()
            }
        }
    }

    // The sound behind the gains is not read on the gain axis.
    QQC2.Label {
        id: gainWords

        Layout.fillWidth: true
        visible: panel.soundBehindGains
        wrapMode: Text.Wrap
        font: AppFonts.small
        color: AppColors.muted
        text: KI18n.i18nc("@info under the gain view of a block, while the sound is drawn behind the curves",
                          "Grey: the sound, on a scale of its own, not the gain axis: 0 dBFS at the top, \u2212100 dBFS at the bottom.")
    }

    // What the levels view draws, and whether any of it is live.
    QQC2.Label {
        id: levelsWords

        Layout.fillWidth: true
        visible: panel.view === "levels"
        wrapMode: Text.Wrap
        font: AppFonts.small
        color: AppColors.muted
        text: [KI18n.i18nc("@info under the levels view of a block",
                           "Grey: sound in. Coloured line: sound out. Dashed: ceiling. Sound in bands a tenth of an octave wide."),
               panel.levelsAudiogramWords, panel.levelsLiveWords].filter(words => words !== "").join(" ")
    }

    QQC2.Label {
        id: fitWords

        Layout.fillWidth: true
        visible: panel.unhelped.length > 0
        wrapMode: Text.WordWrap
        font: AppFonts.small
        color: AppColors.muted
        text: KI18n.i18ncp("@info bands where the fit asked for more than the block may give",
                           "In the marked band more gain is unlikely to help. Frequency Lowering can move the sound to where it is heard.",
                           "In the %1 marked bands more gain is unlikely to help. Frequency Lowering can move the sound to where it is heard.",
                           panel.unhelped.length)
    }

    // --- the points ---

    // Beside each other and out of the inspector: a point can be added with
    // none chosen. Sixteen bands have no points: not there at all.
    RowLayout {
        Layout.fillWidth: true
        visible: panel.throughPoints
        spacing: Kirigami.Units.smallSpacing

        QQC2.Button {
            id: addControl

            enabled: bands.placed.length < bands.pointCount
            Accessible.ignored: !panel.throughPoints
            Accessible.description: addControl.enabled ? "" : pointsFullWords.text
            text: KI18n.i18nc("@action:button put a new control point on the curves", "Add Point")
            icon.name: "list-add"
            onClicked: panel.addPoint(panel.hzForNewPoint())
            // Space and Return are this button's while it has the keyboard,
            // not the window's Run.
            Keys.onShortcutOverride: event => {
                event.accepted = event.key === Qt.Key_Space;
            }
            Keys.onReturnPressed: addControl.click()
            Keys.onEnterPressed: addControl.click()
        }

        QQC2.Button {
            id: removeControl

            visible: panel.throughPoints && panel.selected >= 0
            Accessible.ignored: !panel.throughPoints
            text: KI18n.i18nc("@action:button take a control point out of the curves", "Remove Point")
            icon.name: "list-remove"
            onClicked: {
                const hadKeyboard = removeControl.activeFocus;
                panel.removePoint(panel.selected);
                // It goes away with the point; the keyboard must not go too.
                if (hadKeyboard) {
                    addControl.forceActiveFocus(Qt.TabFocusReason);
                }
            }
            Keys.onShortcutOverride: event => {
                event.accepted = event.key === Qt.Key_Space;
            }
            Keys.onReturnPressed: removeControl.click()
            Keys.onEnterPressed: removeControl.click()
        }

        Item {
            Layout.fillWidth: true
        }
    }

    // A disabled button shows no tooltip, so the reason is in plain words.
    QQC2.Label {
        id: pointsFullWords

        Layout.fillWidth: true
        visible: panel.throughPoints && !addControl.enabled
        wrapMode: Text.WordWrap
        font: AppFonts.small
        color: AppColors.muted
        text: KI18n.i18nc("@info why Add Point cannot be pressed, '24 points'",
                          "A block holds %1 points. Remove one to add another.", bands.pointCount)
    }

    // --- the band inspector ---

    ColumnLayout {
        id: inspector

        /// The chosen band's settings, or the chosen point's.
        readonly property var band: panel.selected < 0 ? ({ soft: 0, average: 0, loud: 0, ceiling: 100 })
                                  : panel.throughPoints ? bands.points[panel.selected]
                                                        : bands.all[panel.selected]
        /// Where the chosen band or point is, and the band whose live
        /// values stand for it: a point's nearest.
        readonly property real hz: panel.selected < 0 ? 0
                                 : panel.throughPoints ? bands.pointValue(panel.selected, "Hz")
                                                       : bands.centresHz[panel.selected]
        readonly property int liveBand: {
            if (panel.selected < 0) {
                return -1;
            }
            if (!panel.throughPoints) {
                return panel.selected;
            }
            let nearest = 0;
            for (let band = 1; band < bands.count; ++band) {
                if (Math.abs(Math.log(bands.centresHz[band] / inspector.hz))
                        < Math.abs(Math.log(bands.centresHz[nearest] / inspector.hz))) {
                    nearest = band;
                }
            }
            return nearest;
        }

        visible: panel.selected >= 0
        Layout.fillWidth: true
        spacing: Kirigami.Units.smallSpacing

        QQC2.Label {
            Layout.fillWidth: true
            font: AppFonts.heading
            color: AppColors.text
            text: panel.selected < 0 ? ""
                : panel.throughPoints
                ? KI18n.i18nc("@title a control point of a Hearing Compensation block, 'Point at 890 Hz'", "Point at %1",
                              panel.hzText(inspector.hz))
                : KI18n.i18nc("@title a band of a Hearing Compensation block, 'Band 5 at 890 Hz'", "Band %1 at %2",
                              panel.selected + 1, panel.hzText(inspector.hz))
        }

        QQC2.Label {
            Layout.fillWidth: true
            font: AppFonts.small
            color: AppColors.muted
            wrapMode: Text.WordWrap
            text: panel.selected >= 0
                ? KI18n.i18nc("@info how a band compresses: '2.0:1 above -40 dBFS'", "Compresses %1:1 above %2 dBFS",
                              isFinite(bands.ratio(inspector.band)) ? bands.ratio(inspector.band).toFixed(1) : "∞",
                              bands.averageInputDbfs)
                : ""
        }

        // The band's input/output curve, as the Dynamics Processor draws
        // its own: level in across, level out up, from the block's law,
        // with a dot where the band is now.
        Item {
            Layout.preferredWidth: bandCurveAxes.leftGutter + bandCurveArea.width + bandCurveAxes.rightGutter
            Layout.preferredHeight: bandCurveAxes.topGutter + bandCurveArea.height + bandCurveAxes.bottomGutter

            PlotAxes {
                id: bandCurveAxes

                anchors.fill: parent
                plot: bandCurveArea
                xOf: dbfs => bandCurveArea.xOf(dbfs)
                yOf: dbfs => bandCurveArea.yOf(dbfs)
                xText: value => panel.bandAxisNumber(value)
                yText: value => panel.bandAxisNumber(value)
                xTicks: [-90, -60, -30, 0]
                yTicks: [-90, -60, -30, 0]
                xTitle: KI18n.i18nc("@label the axis across a band's input/output curve", "In, dBFS")
                yTitle: KI18n.i18nc("@label the axis up a band's input/output curve", "Out, dBFS")
                widestYText: panel.bandAxisNumber(-90)
            }

            Item {
                id: bandCurveArea

                readonly property real quietestDbfs: -90
                readonly property var curve: {
                    const points = [];
                    if (bandCurveArea.width <= 0 || panel.selected < 0) {
                        return points;
                    }
                    for (let level = bandCurveArea.quietestDbfs; level <= 0; level += 1) {
                        points.push(Qt.point(bandCurveArea.xOf(level),
                                             bandCurveArea.yOf(level + bands.steadyGain(inspector.band, level))));
                    }
                    return points;
                }
                /// The band's level and gain now, while the block publishes them.
                readonly property bool live: inspector.liveBand >= 0 && panel.nowLevels.length > inspector.liveBand
                readonly property point now: bandCurveArea.live
                    ? Qt.point(bandCurveArea.xOf(panel.nowLevels[inspector.liveBand]),
                               bandCurveArea.yOf(panel.nowLevels[inspector.liveBand] + panel.nowGains[inspector.liveBand]))
                    : Qt.point(0, 0)

                function xOf(dbfs: real): real {
                    const clamped = Math.max(bandCurveArea.quietestDbfs, Math.min(0, dbfs));
                    return bandCurveArea.width * (clamped - bandCurveArea.quietestDbfs) / -bandCurveArea.quietestDbfs;
                }

                function yOf(dbfs: real): real {
                    const clamped = Math.max(bandCurveArea.quietestDbfs, Math.min(0, dbfs));
                    return bandCurveArea.height * -clamped / -bandCurveArea.quietestDbfs;
                }

                x: bandCurveAxes.leftGutter
                y: bandCurveAxes.topGutter
                width: Kirigami.Units.gridUnit * 8
                height: Kirigami.Units.gridUnit * 8
                clip: true

                Shape {
                    anchors.fill: parent
                    preferredRendererType: Shape.CurveRenderer

                    // Unchanged, for the curve to be read against.
                    ShapePath {
                        strokeColor: AppColors.border
                        strokeWidth: 1
                        fillColor: "transparent"
                        startX: 0
                        startY: bandCurveArea.height

                        PathLine {
                            x: bandCurveArea.width
                            y: 0
                        }
                    }

                    ShapePath {
                        strokeColor: panel.tint
                        strokeWidth: 2
                        fillColor: "transparent"
                        joinStyle: ShapePath.RoundJoin

                        PathPolyline {
                            id: bandCurvePolyline

                            path: bandCurveArea.curve
                        }
                    }
                }

                Rectangle {
                    id: bandCurveDot

                    visible: bandCurveArea.live
                    x: bandCurveArea.now.x - width / 2
                    y: bandCurveArea.now.y - height / 2
                    width: 8
                    height: 8
                    radius: width / 2
                    color: AppColors.text
                }
            }
        }

        Repeater {
            model: panel.selected < 0 ? [] : panel.throughPoints ? ["Hz"].concat(bands.settings) : bands.settings

            delegate: ParamRow {
                required property var modelData

                objectName: modelData === "Ceiling" ? "bandCeilingRow" : ""
                readonly property string settingId: panel.throughPoints ? bands.pointParamId(panel.selected, modelData)
                                                                        : bands.paramId(panel.selected, modelData)

                blockId: panel.blockId
                descriptor: BlockCatalogue.describeParam(panel.typeId, settingId)
                label: panel.fieldName(modelData)
                currentValue: panel.params[settingId]
                valueText: modelData === "Ceiling" ? value => bands.ceilingText(value) : null
                // Typed in dBFS, which is what the words say. No second step:
                // this glides, and Output ceiling stands behind it.
                typedOffset: modelData === "Ceiling" ? bands.listeningOffsetDb : NaN
                Layout.fillWidth: true
            }
        }
    }

    // --- the settings over every band ---

    ParamRow {
        blockId: panel.blockId
        descriptor: BlockCatalogue.describeParam(panel.typeId, "speed")
        label: KI18n.i18nc("@label how quickly the gain follows the sound", "Speed")
        currentValue: panel.params.speed
        Layout.fillWidth: true
    }

    LimitRow {
        id: loudnessRow

        Layout.fillWidth: true
        blockId: panel.blockId
        paramId: "loudnessDb"
        typeId: panel.typeId
        label: KI18n.i18nc("@label a gain over every band", "Loudness")
        unit: panel.decibelWord
        valueText: value => panel.liftText(value)
        fixedStop: panel.loudnessStop
        buttonAlways: false
        buttonText: KI18n.i18nc("@action:button take Loudness past the line, which asks first", "Go Further…")
        stopWords: KI18n.i18nc("@info said at the end of a slider", "Loudness stops here. To go on, use Go Further.")
        question: KI18n.i18nc("@info the question over a number, 'Loudness is +10 dB'", "Loudness is %1. Take it to:",
                              panel.liftText(loudnessRow.value))
    }

    ParamRow {
        blockId: panel.blockId
        descriptor: BlockCatalogue.describeParam(panel.typeId, "noiseFloorDb")
        label: KI18n.i18nc("@label below this level soft sound is not lifted", "Noise floor")
        currentValue: panel.params.noiseFloorDb
        Layout.fillWidth: true
    }

    // --- the limits, apart from what shapes the sound ---

    CollapsibleSection {
        id: limitsSection

        Layout.fillWidth: true
        title: KI18n.i18nc("@title:group the digital limits of a block", "Limits")
        note: KI18n.i18nc("@info what the limits are not", "Digital, not at your ear")
        expanded: true

        LimitRow {
            id: mostGainRow

            Layout.fillWidth: true
            blockId: panel.blockId
            paramId: "maximumGainDb"
            typeId: panel.typeId
            label: KI18n.i18nc("@label the most gain any band is given", "Most gain")
            unit: panel.decibelWord
            valueText: value => KI18n.i18nc("@item a gain in decibels", "%1 dB", Math.round(value))
            stopWords: KI18n.i18nc("@info said at the end of a slider", "Most gain stops here. To raise it, use Raise.")
            question: KI18n.i18nc("@info the question over a number", "Most gain is %1 dB. Raise it to:",
                                  Math.round(mostGainRow.value))
        }

        LimitRow {
            id: outputCeilingRow

            Layout.fillWidth: true
            blockId: panel.blockId
            paramId: "limiterCeilingDb"
            typeId: panel.typeId
            label: KI18n.i18nc("@label the level nothing goes above", "Output ceiling")
            unit: panel.dbfsWord
            valueText: value => KI18n.i18nc("@item a level, 0 is full scale", "%1 dBFS", Math.round(value))
            stopWords: KI18n.i18nc("@info said at the end of a slider", "Output ceiling stops here. To raise it, use Raise.")
            question: KI18n.i18nc("@info the question over a number", "Output ceiling is %1 dBFS. Raise it to:",
                                  Math.round(outputCeilingRow.value))
        }

        LimitActing {
            id: limitActing

            blockId: panel.blockId
            // The first of what the block publishes: the final limiter.
            slot: 0
        }
    }

    // --- the audiogram ---

    CollapsibleSection {
        id: audiogramSection

        Layout.fillWidth: true
        title: KI18n.i18nc("@title:group the quietest levels one ear hears, at each frequency", "Audiogram")

        ColumnLayout {
            Layout.fillWidth: true
            spacing: Kirigami.Units.smallSpacing

            ParamRow {
                blockId: panel.blockId
                descriptor: BlockCatalogue.describeParam(panel.typeId, "audiogramUnit")
                label: KI18n.i18nc("@label what the audiogram's levels are measured in", "Measured in")
                currentValue: panel.params.audiogramUnit
                Layout.fillWidth: true
            }

            // **Two lines a frequency**: what was heard on the first,
            // the "too loud" level under it. Five controls on one line asked
            // for more than the card has, and the whole panel was pushed out
            // past its right edge. The choices shrink; the numbers keep the
            // room their digits need.
            GridLayout {
                Layout.fillWidth: true
                columns: 3
                columnSpacing: Kirigami.Units.smallSpacing
                rowSpacing: 0
                // **Named as a group**: a line for each frequency, read under
                // the audiogram's name.
                Accessible.role: Accessible.Grouping
                Accessible.name: KI18n.i18nc("@title:group the quietest levels one ear hears, at each frequency", "Audiogram")

                Repeater {
                    model: panel.audiogramHz

                    delegate: QQC2.Label {
                        required property var modelData
                        required property int index

                        Layout.row: index * 2
                        Layout.column: 0
                        text: panel.hzText(modelData)
                        color: AppColors.text
                    }
                }

                Repeater {
                    model: panel.audiogramHz

                    delegate: QQC2.ComboBox {
                        id: markBox

                        required property var modelData
                        required property int index

                        readonly property string paramId: "audiogram" + modelData

                        Layout.row: index * 2
                        Layout.column: 1
                        Layout.fillWidth: true
                        Layout.minimumWidth: Kirigami.Units.gridUnit * 4
                        model: panel.audiogramMarks.map(mark => ChoiceWords.audiogramMarkName(mark))
                        currentIndex: panel.audiogramMarks.indexOf(panel.params[markBox.paramId] ?? "none")
                        onActivated: index => SessionModel.setParam(panel.blockId, markBox.paramId,
                                                                   panel.audiogramMarks[index])
                        // **Its frequency and its ear**: fifteen lists in a
                        // row are fifteen "—" to a screen reader otherwise.
                        Accessible.name: KI18n.i18nc("@label:listbox what one ear heard at a frequency of an audiogram, '1 kHz, left ear'",
                                                     "Audiogram at %1, %2", panel.hzText(modelData), panel.earText)
                    }
                }

                Repeater {
                    model: panel.audiogramHz

                    delegate: QQC2.SpinBox {
                        id: levelBox

                        required property var modelData
                        required property int index

                        readonly property string paramId: "audiogram" + modelData + "Db"

                        Layout.row: index * 2
                        Layout.column: 2
                        Layout.preferredWidth: panel.audiogramNumberWidth
                        enabled: (panel.params["audiogram" + modelData] ?? "none") !== "none"
                        from: -140
                        to: 140
                        editable: true
                        value: panel.params[levelBox.paramId] ?? 0
                        onValueModified: SessionModel.setParam(panel.blockId, levelBox.paramId, levelBox.value)
                        Accessible.name: KI18n.i18nc("@label:spinbox the quietest level one ear heard at a frequency, '1 kHz, left ear'",
                                                     "Heard at, %1, %2", panel.hzText(modelData), panel.earText)
                    }
                }

                Repeater {
                    model: panel.audiogramHz

                    delegate: QQC2.CheckBox {
                        id: tooLoudBox

                        required property var modelData
                        required property int index

                        Layout.row: index * 2 + 1
                        Layout.column: 1
                        Layout.fillWidth: true
                        Layout.minimumWidth: Kirigami.Units.gridUnit * 4
                        text: KI18n.i18nc("@option:check a 'too loud' level was measured at this frequency", "Too loud given")
                        Accessible.name: KI18n.i18nc("@option:check a 'too loud' level was measured for one ear at a frequency, '1 kHz, left ear'",
                                                     "Too loud given, %1, %2", panel.hzText(modelData), panel.earText)
                        // Whole on hover when a narrow card cuts it.
                        QQC2.ToolTip.text: tooLoudBox.text
                        QQC2.ToolTip.visible: tooLoudBox.hovered && tooLoudBox.implicitContentWidth > tooLoudBox.availableWidth
                        QQC2.ToolTip.delay: Kirigami.Units.toolTipDelay
                        checked: panel.params["audiogram" + modelData + "TooLoud"] === true
                        onToggled: SessionModel.setParam(panel.blockId, "audiogram" + modelData + "TooLoud", checked)
                    }
                }

                Repeater {
                    model: panel.audiogramHz

                    delegate: QQC2.SpinBox {
                        id: tooLoudLevel

                        required property var modelData
                        required property int index

                        readonly property string paramId: "audiogram" + modelData + "TooLoudDb"

                        Layout.row: index * 2 + 1
                        Layout.column: 2
                        Layout.preferredWidth: panel.audiogramNumberWidth
                        enabled: panel.params["audiogram" + modelData + "TooLoud"] === true
                        from: -140
                        to: 140
                        editable: true
                        value: panel.params[tooLoudLevel.paramId] ?? 0
                        onValueModified: SessionModel.setParam(panel.blockId, tooLoudLevel.paramId, tooLoudLevel.value)
                        Accessible.name: KI18n.i18nc("@label:spinbox the level at which sound becomes too loud for one ear, '1 kHz, left ear'",
                                                     "Too loud at, %1, %2", panel.hzText(modelData), panel.earText)
                    }
                }
            }

            QQC2.Button {
                id: fitControl

                text: KI18n.i18nc("@action:button", "Fit from Audiogram")
                icon.name: "draw-freehand"
                onClicked: panel.fit()
            }
        }
    }

    QQC2.Button {
        id: copyControl

        enabled: panel.otherBlock !== ""
        text: KI18n.i18nc("@action:button take the other ear's block's band settings", "Copy from the Other Ear")
        icon.name: "edit-copy"
        onClicked: panel.askBeforeCopying()
    }

    AppPromptDialog {
        id: copyAsk

        parent: QQC2.Overlay.overlay
        title: KI18n.i18nc("@title:window", "Copy from the Other Ear")
        subtitle: KI18n.i18nc("@info", "The other ear's limits are higher than this ear's. The copy raises them.")
        standardButtons: Kirigami.Dialog.Cancel
        customFooterActions: [
            Kirigami.Action {
                text: KI18n.i18nc("@action:button copy, which raises a limit", "Raise and Copy")
                onTriggered: {
                    copyAsk.close();
                    panel.copyFromOtherEar();
                }
            }
        ]
    }
}
