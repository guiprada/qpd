-- Tests for population_io.restore: species IDs after a resume.
--
-- restore() recreates each saved species with a NEW id (ann_neat's species
-- counter restarts in a fresh process). These tests check that:
--   - each saved species comes back as its own species, even when two saved
--     leaders are closer than the threshold (speciate's force_new);
--   - history entries are re-pointed at the new ids, and the per-species
--     history counts are rebuilt from them;
--   - entries of species that were not saved are dropped, not kept under an
--     old id that may now belong to a different, live species.

package.preload["qpd.gamestate"] = function()
	return {
		switch = function(name) error("gamestate.switch(\"" .. tostring(name) .. "\") called") end,
		register = function() end,
	}
end

local runner = require "runner"
local ANN    = require "qpd.ann_neat"
local pop_io = require "qpd.population_io"

require("qpd.random").seed(12345)

local t = runner.new("population_io")

-- restore() prints progress; keep the test output readable.
local real_print = print
local function quietly(f) print = function() end; local ok, err = pcall(f); print = real_print; assert(ok, err) end

-- The smallest stand-in for Extincao-5's GeneticPopulation that restore()
-- touches.
local function new_population()
	local gp = {
		_species = {},
		_specie_threshold = 0.3,
		_species_history_count = {},
		_history = {},
		_history_fitness_sum = 0,
		_count = 0,
		_active_size = 1,
	}
	function gp:get_species() return self._species end
	function gp:get_generation() return 0 end
	function gp:new_specie(sp)
		if sp then self._species_history_count[sp:get_id()] = 0 end
	end
	return gp
end

local function genome_data()
	return ANN:new_genome(2, "identity", nil, 1, "tanh", nil, nil, true, "tanh", nil)
		:get_genome():serialize()
end

-- Saved species ids 5 and 7. Both leaders are the SAME genome (distance 0),
-- so without force_new the second would join the first.
-- Population history: three entries of 5, two of 7, and four of species 1,
-- which was not saved (it went extinct). The restored species get ids 1 and
-- 2, so the old id 1 collides with a live species' new id.
local leader = genome_data()
local function entry(id, fitness) return { fitness = fitness, specie_id = id, genome = leader } end
local data = {
	innovation_manager = ANN.get_innovation_state(),
	species = {
		{ id = 5, history_fitness_sum = 3, leader_genome = leader,
		  history = { entry(5, 1), entry(5, 2) } },
		{ id = 7, history_fitness_sum = 7, leader_genome = leader,
		  history = { entry(7, 3), entry(7, 4) } },
	},
	history = {
		entry(5, 10), entry(5, 11), entry(5, 12),
		entry(7, 20), entry(7, 21),
		entry(1, 30), entry(1, 31), entry(1, 32), entry(1, 33),
	},
	history_fitness_sum = 220,
	count = 0,
}

local gp = new_population()
quietly(function() pop_io.restore(gp, data) end)

local species = gp:get_species()
t:eq(#species, 2, "restore: each saved species comes back on its own (force_new)")

local first, second = species[1], species[2]
-- The collision case below needs the first restored species to get id 1,
-- the same as the unsaved species' old id. Nothing earlier in this process
-- may have created a species.
t:eq(first and first:get_id(), 1, "restore: precondition -- first restored species gets id 1 (collides with old id 1)")
t:ok(first and second and first ~= second, "restore: two distinct species objects")

-- Species-level history: every entry carries its species' new id.
local stale = 0
for _, sp in ipairs(species) do
	for _, he in ipairs(sp._history) do
		if he._specie_id ~= sp:get_id() then stale = stale + 1 end
	end
end
t:eq(stale, 0, "restore: species history entries carry their species' new id")
t:eq(#first._history + #second._history, 4, "restore: species histories kept separately (none overwritten)")

-- Population history: the four entries of the unsaved species are dropped.
t:eq(#gp._history, 5, "restore: history entries of unsaved species are dropped")
local ids = {}
for _, he in ipairs(gp._history) do ids[he._specie_id] = (ids[he._specie_id] or 0) + 1 end
t:eq(ids[first:get_id()], 3, "restore: old id 5 re-pointed to its new id")
t:eq(ids[second:get_id()], 2, "restore: old id 7 re-pointed to its new id")
t:eq(gp._history_fitness_sum, 10 + 11 + 12 + 20 + 21, "restore: fitness sum covers only the kept entries")

-- Counts rebuilt from history. With the old `id_map[x] or x` fallback, the
-- unsaved species' old id 1 equalled the new id of the first species and its
-- four entries were counted against it (7 instead of 3).
t:eq(gp._species_history_count[first:get_id()], 3, "restore: first species' history count is 3, not inflated by a colliding old id")
t:eq(gp._species_history_count[second:get_id()], 2, "restore: second species' history count is 2")

return t:summary()
