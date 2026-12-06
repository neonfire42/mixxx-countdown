var PebbleCountdown = {
    timer: 0,

    init: function () {
        console.log("Pebble Countdown mapping started");
        PebbleCountdown.publish();
        PebbleCountdown.timer = engine.beginTimer(150, PebbleCountdown.publish);
    },

    shutdown: function () {
        if (PebbleCountdown.timer) engine.stopTimer(PebbleCountdown.timer);
    },

    publish: function () {
        for (var deck = 1; deck <= 2; deck++) {
            var group = "[Channel" + deck + "]";
            var duration = engine.getValue(group, "duration");
            var position = engine.getValue(group, "playposition");
            var flags = 0;
            var remaining = 0;
            var remainingPercent = 0;
            if (Number.isFinite(duration) && duration > 0 && Number.isFinite(position)) {
                var fractionLeft = Math.max(0, Math.min(1, 1 - position));
                remainingPercent = Math.ceil(fractionLeft * 100 - 1e-10);
                var speed = engine.getValue(group, "rate_ratio");
                var seconds = duration * fractionLeft / (speed > 0 ? speed : 1);
                remaining = Math.min(16383, Math.ceil(seconds));
                flags = 1;
                if (engine.getValue(group, "play_latched")) flags |= 2;
                if (engine.getValue(group, "loop_enabled")) flags |= 4;
                if (engine.getValue(group, "reverse")) flags |= 8;
            }
            // Pitch bend carries the 14-bit seconds value. CC 110 commits the deck state.
            midi.sendShortMsg(0xE0 + deck - 1, remaining & 127, remaining >> 7);
            midi.sendShortMsg(0xB0 + deck - 1, 111, remainingPercent);
            var warning = flags === 3 && engine.getValue(group, "end_of_track") > 0;
            midi.sendShortMsg(0xB0 + deck - 1, 112, warning ? 1 : 0);
            midi.sendShortMsg(0xB0 + deck - 1, 110, flags);
        }
    }
};
