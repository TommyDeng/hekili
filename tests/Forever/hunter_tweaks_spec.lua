-- tests/Forever/hunter_tweaks_spec.lua: the personal fork's Hunter additions (branch hunter-tweaks), through the real
-- engine on the Beast Mastery Turret pack: Serpent Sting's immunity memory, the melee lines (and no shots) inside 8 yd,
-- the health limits of Serpent Sting and Hunter's Mark, and Concussive Shot on a target running at us.
local ld = require("Forever.helpers.load_druid")
local headless = require("Game.harness.headless")

local FILE = "src/Hekili_Hunter/Hunter.lua"
local IMMUNE_NPC, OTHER_NPC = 12345, 777
local function guidOf(npc)
    return ("Creature-0-1-2-3-%d-00000ABCDE"):format(npc)
end

local function idsOf(a)
    local ids = { a.id }
    local copy = a.copy
    if type(copy) == "number" then
        ids[#ids + 1] = copy
    elseif type(copy) == "table" then
        for _, id in ipairs(copy) do
            ids[#ids + 1] = id
        end
    end
    return ids
end

local function character()
    local w = ld.load(nil, FILE, "HUNTER")
    local known = {}
    for _, a in pairs(w.abilities) do
        for _, id in ipairs(idsOf(a)) do
            known[#known + 1] = id
        end
    end
    return {
        class = "HUNTER",
        classID = 3,
        specID = 1484,
        level = 60,
        known = known,
        talents = {},
        power = { type = 0, token = "MANA", max = 5000, value = 5000 },
        speed = { 3.5 },
    }
end

describe("Forever Hunter tweaks (personal fork)", function()
    local H, t

    -- the recommendations' action names after one cycle at the target's distance `d`
    local function recsAt(d)
        H.ctl.distance.target = d
        for _ = 1, 4 do -- the engine may spread one recommendation pass over several updates
            t = t + 0.05
            assert.is_true(headless.cycle(H, t))
        end
        local out = {}
        for i, r in ipairs(H.Hekili.Engine.Output.Primary.recs) do
            out[i] = r.actionName
        end
        return out
    end
    local function has(list, name)
        for _, v in ipairs(list) do
            if v == name then
                return true
            end
        end
        return false
    end
    local function fireImmune(npc, spellID)
        local hooks = H.Hekili.Class.hooks.COMBAT_LOG_EVENT_UNFILTERED
        for _, hook in ipairs(hooks) do
            hook(t, "SPELL_MISSED", false, H.Hekili.State.GUID, "", 0, 0, guidOf(npc), "Fire Elemental", 0, 0, spellID, "", 8, "IMMUNE")
        end
        H.Hekili:ForceUpdate("SPELL_MISSED") -- as the engine does for our refused ability (Events.lua)
    end

    -- in combat at a live target 25 yd away; `raw`: the facade rows the client answers (headless.new)
    local function start(raw)
        H = headless.new({ character = character(), pack = "Beast Mastery Turret (wowsims.com)", raw = raw })
        H.ctl.healthPlain = raw ~= nil -- the raw rows read the player's health too
        H.ctl.exists.pet = true -- no Call Pet in the way
        H.ctl.level.target, H.ctl.distance.target = 60, 25
        H.ctl.guid.target = guidOf(IMMUNE_NPC)
        H.Fire("PLAYER_TARGET_CHANGED")
        H.ctl.combat = true
        H.Fire("PLAYER_REGEN_DISABLED")
        assert.is_true(H.Hekili.Engine.Subscribe("Primary", function() end))
        t = H.ctl.now
    end
    before_each(function()
        start()
    end)

    it("loads without errors", function()
        assert.are.same({}, H.loadErrors)
    end)

    describe("Serpent Sting by creature type", function()
        it("skips Serpent Sting on an elemental or a mechanical, and on a beast recommends it", function()
            assert.is_true(has(recsAt(25), "serpent_sting")) -- the fake's default type: beast
            for _, kind in ipairs({ "elemental", "mechanical" }) do
                H.ctl.creature.target = kind
                H.Hekili:ForceUpdate("test")
                assert.is_false(has(recsAt(25), "serpent_sting"), kind)
                assert.is_false((H.Hekili.State:IsUsable("serpent_sting")), kind)
            end
            H.ctl.creature.target = "undead"
            H.Hekili:ForceUpdate("test")
            assert.is_true(has(recsAt(25), "serpent_sting"))
            assert.are.same({}, H.errors)
        end)
    end)

    describe("Serpent Sting immunity", function()
        it("stops recommending Serpent Sting at a creature it was immune on, and only there", function()
            assert.is_true(has(recsAt(25), "serpent_sting"))
            fireImmune(IMMUNE_NPC, 13555) -- a higher rank: every rank counts
            assert.is_false(has(recsAt(25), "serpent_sting"))
            assert.is_false((H.Hekili.State:IsUsable("serpent_sting")))
            -- another creature: still recommended
            H.ctl.guid.target = guidOf(OTHER_NPC)
            H.Fire("PLAYER_TARGET_CHANGED")
            recsAt(25) -- the new target's first range poll
            assert.is_true(has(recsAt(25), "serpent_sting"))
            assert.are.same({}, H.errors)
        end)

        it("ignores another spell's immunity and another caster's", function()
            fireImmune(IMMUNE_NPC, 3044) -- Arcane Shot
            local hooks = H.Hekili.Class.hooks.COMBAT_LOG_EVENT_UNFILTERED
            for _, hook in ipairs(hooks) do
                hook(t, "SPELL_MISSED", false, "Player-99", "", 0, 0, guidOf(IMMUNE_NPC), "", 0, 0, 1978, "", 8, "IMMUNE")
                hook(t, "SPELL_MISSED", false, H.Hekili.State.GUID, "", 0, 0, guidOf(IMMUNE_NPC), "", 0, 0, 1978, "", 8, "DODGE")
            end
            assert.is_true(has(recsAt(25), "serpent_sting"))
        end)

        it("recommends it again with the setting off", function()
            fireImmune(IMMUNE_NPC, 1978)
            assert.is_false(has(recsAt(25), "serpent_sting"))
            H.Hekili.State.settings.skip_sting_immune = false
            local spec = H.Hekili.DB and H.Hekili.DB.profile and H.Hekili.DB.profile.specs
            for _, s in pairs(spec or {}) do
                if type(s) == "table" and s.settings then
                    s.settings.skip_sting_immune = false
                end
            end
            assert.is_true(has(recsAt(25), "serpent_sting"))
            H.ctl.creature.target = "elemental" -- the one switch covers the creature types too
            H.Hekili:ForceUpdate("test")
            assert.is_true(has(recsAt(25), "serpent_sting"))
        end)
    end)

    describe("melee inside 8 yd", function()
        it("counts a 5-8 yd bracket as melee (a big target)", function()
            -- in game Auto Shot's minimum range adds an 8 yd check; the harness has none, so its answer is set here
            local lib = H.env.LibStub("LibRangeCheck-3.0")
            local real = lib.GetRange
            function lib.GetRange(self, unit, ...)
                if unit == "target" then
                    return 5, 8
                end
                return real(self, unit, ...)
            end
            local close = recsAt(7)
            lib.GetRange = real
            assert.is_true(close[1] == "raptor_strike" or close[1] == "wing_clip", tostring(close[1]))
            assert.is_false(has(close, "multi_shot"), table.concat(close, " "))
            assert.are.same({}, H.errors)
        end)

        it("recommends Raptor Strike or Wing Clip first within 8 yd, and none at range", function()
            local close = recsAt(3)
            assert.is_true(close[1] == "raptor_strike" or close[1] == "wing_clip", tostring(close[1]))
            local far = recsAt(25)
            assert.is_false(has(far, "raptor_strike") or has(far, "wing_clip") or has(far, "mongoose_bite"))
            assert.are.same({}, H.errors)
        end)
    end)

    -- one of our settings, for the running engine and the saved profile
    local function set(key, value)
        H.Hekili.State.settings[key] = value
        for _, s in pairs(H.Hekili.DB.profile.specs or {}) do
            if type(s) == "table" and s.settings then
                s.settings[key] = value
            end
        end
    end
    local SHOTS = {
        "serpent_sting",
        "hunters_mark",
        "arcane_shot",
        "aimed_shot",
        "multi_shot",
        "sniper_shot",
        "concussive_shot",
    }

    describe("no shots inside 8 yd", function()
        it("withholds every shot but Summon Hawk, Serpent Sting and Hunter's Mark within 8 yd, and none of them at range", function()
            local close = recsAt(3)
            for _, key in ipairs(SHOTS) do
                assert.is_false(has(close, key), key)
                assert.is_false((H.Hekili.State:IsUsable(key)), key)
            end
            recsAt(25)
            for _, key in ipairs(SHOTS) do
                assert.is_true((H.Hekili.State:IsUsable(key)), key)
            end
            assert.are.same({}, H.errors)
        end)

        it("keeps them within 8 yd with the setting off", function()
            set("melee_when_close", false)
            recsAt(3)
            for _, key in ipairs(SHOTS) do
                assert.is_true((H.Hekili.State:IsUsable(key)), key)
            end
            assert.are.same({}, H.errors)
        end)
    end)

    it("recommends Disengage and Summon Hawk among the melee abilities within 8 yd", function()
        H.ctl.unitIs.targettarget = "player"
        local close = recsAt(3)
        assert.is_true(has(close, "summon_hawk"), table.concat(close, " "))
        assert.is_true(has(close, "disengage"), table.concat(close, " "))
        assert.is_false(has(recsAt(25), "disengage"))
        for _, id in ipairs({ 1293241, 1293525, 1293526, 1293527 }) do
            H.ctl.known[id] = nil
        end
        H.Fire("SPELLS_CHANGED")
        close = recsAt(3)
        assert.is_true(has(close, "disengage"), table.concat(close, " "))
        assert.are.same({}, H.errors)
    end)

    it("withholds Disengage within 8 yd while the target attacks someone else", function()
        H.ctl.unitIs.targettarget = "pet"
        local close = recsAt(3)
        assert.is_false(has(close, "disengage"), table.concat(close, " "))
        assert.is_true(has(close, "raptor_strike") or has(close, "wing_clip"), table.concat(close, " "))
        assert.are.same({}, H.errors)
    end)

    describe("the health limits", function()
        -- the target's health as the client has it: in game it is hidden in combat and the belief estimates it
        before_each(function()
            start({ "UnitHealth", "UnitHealthMax" })
        end)
        local function healthAt(pct)
            H.ctl.unitHealth.target, H.ctl.unitHealthMax.target = pct, 100
            H.Fire("UNIT_HEALTH", "target")
            H.Fire("PLAYER_TARGET_CHANGED")
            recsAt(25)
            return recsAt(25)
        end

        it("withholds Serpent Sting and Hunter's Mark below 20% by default, and not at or above it", function()
            for _, key in ipairs({ "serpent_sting", "hunters_mark" }) do
                healthAt(50)
                assert.is_true((H.Hekili.State:IsUsable(key)), key)
                healthAt(20)
                assert.is_true((H.Hekili.State:IsUsable(key)), key)
                local low = healthAt(15)
                assert.is_false((H.Hekili.State:IsUsable(key)), key)
                assert.is_false(has(low, key), key)
            end
            assert.is_true((H.Hekili.State:IsUsable("arcane_shot"))) -- the other shots have no limit
            assert.are.same({}, H.errors)
        end)

        it("has one limit per spell, and 0 turns it off", function()
            set("serpent_sting_min_health", 0)
            healthAt(15)
            assert.is_true((H.Hekili.State:IsUsable("serpent_sting")))
            assert.is_false((H.Hekili.State:IsUsable("hunters_mark")))
            assert.are.same({}, H.errors)
        end)
    end)

    describe("Concussive Shot on a charging target", function()
        local function charge(targetOfTarget)
            H.ctl.unitIs.targettarget = targetOfTarget
            local last
            for _, d in ipairs({ 30, 30, 24, 24, 18 }) do
                last = recsAt(d)
            end
            return last
        end

        it("recommends it when the target closes in on us, Intimidation unknown", function()
            H.ctl.known[19577] = nil
            H.Fire("SPELLS_CHANGED")
            local recs = charge("player")
            assert.are.equal("concussive_shot", recs[1])
            assert.are.same({}, H.errors)
        end)

        it("recommends Intimidation first when it is known and a pet is out", function()
            assert.are.equal("intimidation", charge("player")[1])
            assert.are.same({}, H.errors)
        end)

        it("does not when the target chases someone else, or stands still", function()
            assert.is_false(has(charge("pet"), "concussive_shot"))
        end)

        it("does not when the target stands still, or the range jitters at a bracket's edge", function()
            H.ctl.unitIs.targettarget = "player"
            for _, d in ipairs({ 20, 20, 20, 24, 18, 24, 18, 24 }) do
                assert.is_false(has(recsAt(d), "concussive_shot"), tostring(d))
            end
        end)
    end)

    describe("the out-of-combat marker", function()
        local function leaveCombat()
            H.ctl.combat = false
            H.Fire("PLAYER_REGEN_ENABLED")
        end
        local function dropTarget()
            H.ctl.exists.target, H.ctl.guid.target = false, nil
            H.Fire("PLAYER_TARGET_CHANGED")
        end

        it("is never shown in combat", function()
            assert.is_false(has(recsAt(25), "ooc_icon"))
        end)

        it("comes first after the precombat buffs, with the white texture, out of combat with no target", function()
            recsAt(25)
            leaveCombat()
            dropTarget()
            recsAt(25)
            local recs = recsAt(25)
            -- only the precombat list's pet and buff lines may come before it (no mark: nothing to mark)
            local pre = { call_pet = true, revive_pet = true, aspect_of_the_hawk = true }
            local at
            for i, a in ipairs(recs) do
                if a == "ooc_icon" then
                    at = i
                    break
                end
                assert.is_true(pre[a] or false, a)
            end
            assert.is_not_nil(at, table.concat(recs, " "))
            local r = H.Hekili.Engine.Output.Primary.recs[at]
            assert.are.equal("Interface\\Buttons\\WHITE8X8", r.texture)
            for i = at + 1, #recs do
                assert.are_not.equal("ooc_icon", recs[i], i)
            end
            assert.are.same({}, H.errors)
        end)

        it("gives the first icon to the opener while a live enemy is targeted, and comes back when it dies", function()
            recsAt(25)
            leaveCombat()
            H.ctl.exists.target = true
            H.Fire("PLAYER_TARGET_CHANGED")
            recsAt(25)
            local recs = recsAt(25)
            assert.is_false(has(recs, "ooc_icon"), table.concat(recs, " "))
            assert.is_not_nil(recs[1])
            H.ctl.dead.target = true
            H.Fire("UNIT_HEALTH", "target")
            H.Fire("PLAYER_TARGET_CHANGED")
            recsAt(25)
            assert.is_true(has(recsAt(25), "ooc_icon"))
            assert.are.same({}, H.errors)
        end)

        it("stays hidden in combat with nothing targeted, and shows once combat ends", function()
            assert.is_false(has(recsAt(25), "ooc_icon"))
            dropTarget()
            recsAt(25)
            local recs = recsAt(25)
            assert.is_false(has(recs, "ooc_icon"), table.concat(recs, " "))
            assert.is_false(has(recs, "hunters_mark"))
            leaveCombat()
            recsAt(25)
            assert.is_true(has(recsAt(25), "ooc_icon"))
            H.ctl.combat = true
            H.Fire("PLAYER_REGEN_DISABLED")
            H.ctl.exists.target, H.ctl.guid.target = true, guidOf(OTHER_NPC)
            H.Fire("PLAYER_TARGET_CHANGED")
            recsAt(25)
            assert.is_false(has(recsAt(25), "ooc_icon"))
            assert.are.same({}, H.errors)
        end)

        it("is not shown with the setting off", function()
            H.Hekili.State.settings.ooc_marker = false
            for _, s in pairs(H.Hekili.DB.profile.specs or {}) do
                if type(s) == "table" and s.settings then
                    s.settings.ooc_marker = false
                end
            end
            leaveCombat()
            dropTarget()
            recsAt(25)
            assert.is_false(has(recsAt(25), "ooc_icon"))
        end)
    end)
end)
