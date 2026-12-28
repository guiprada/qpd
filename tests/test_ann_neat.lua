-- Tests for ann_neat.lua: link enabling, add_neuron, add_link, compatibility.
--
-- Regression tests for a71fa81. `self._enabled = value or true` cannot store
-- false in Lua (`false or true` is true), so set_enabled(false) silently did
-- nothing: add_neuron kept the link it had split beside the new two-hop path,
-- and from_data resurrected saved disabled links.

-- ann_neat only uses gamestate to switch to an error screen; stub it so a
-- failure raises a Lua error here rather than needing LÖVE.
package.preload["qpd.gamestate"] = function()
	return {
		switch = function(name) error("gamestate.switch(\"" .. tostring(name) .. "\") called") end,
		register = function() end,
	}
end

local runner = require "runner"
local ANN    = require "qpd.ann_neat"

-- qpd.random seeds from os.time() on load, so results would change every
-- second. Fix the seed so a failure always reproduces.
require("qpd.random").seed(12345)

local t = runner.new("ann_neat")

-- ---- helpers ----

local function make_ann(n_in, n_out)
	return ANN:new_genome(
		n_in,  "identity", nil,
		n_out, "tanh",     nil,
		nil, true,  -- fully connected
		"tanh", nil)
end

local function count_disabled(genome)
	local n = 0
	for _, link in ipairs(genome._links) do
		if not link:is_enabled() then n = n + 1 end
	end
	return n
end

local function count_hidden(genome)
	local n = 0
	for _, neuron in ipairs(genome._neurons) do
		if neuron:get_neuron_type() == "hidden" then n = n + 1 end
	end
	return n
end

-- ---- set_enabled stores what it is given ----

local link = make_ann(2, 1):get_genome()._links[1]
t:ok(link:is_enabled() == true, "new link starts enabled")

link:set_enabled(false)
t:eq(link:is_enabled(), false, "set_enabled(false) disables the link")

link:set_enabled(true)
t:eq(link:is_enabled(), true, "set_enabled(true) re-enables the link")

link:set_enabled(false)
link:set_enabled()
t:eq(link:is_enabled(), true, "bare set_enabled() still defaults to enabled")

-- ---- set_loopback stores what it is given ----
-- It had the same `value or true` bug as set_enabled.

local neuron = make_ann(2, 1):get_genome()._neurons[1]
neuron:set_loopback(true)
t:eq(neuron:is_loopback(), true, "set_loopback(true) marks the neuron")
neuron:set_loopback(false)
t:eq(neuron:is_loopback(), false, "set_loopback(false) clears the mark")
neuron:set_loopback()
t:eq(neuron:is_loopback(), true, "bare set_loopback() still defaults to true")

-- ---- add_neuron replaces the link it splits ----
-- A fully connected 2-in/1-out genome has splittable links on every call
-- (each split adds two new enabled links), so each call must add exactly one
-- hidden neuron and disable exactly one link. Before add_neuron collected the
-- splittable links first, it made 5 random picks and could add nothing.

local genome = make_ann(2, 1):get_genome()
t:eq(count_disabled(genome), 0, "add_neuron: fresh genome has no disabled links")

local SPLITS = 5
for _ = 1, SPLITS do genome:add_neuron() end

local hidden = count_hidden(genome)
t:eq(hidden, SPLITS, "add_neuron: exactly one hidden neuron per call")
t:eq(count_disabled(genome), hidden, "add_neuron: one disabled link per hidden neuron")

-- The old random-pick version missed on only a few percent of calls, so one
-- genome can pass by luck. 50 genomes of 20 splits each: the old code left at
-- least one short on ~28% of seeds PER GENOME, so all 50 passing by luck is
-- effectively impossible.
local short = 0
for _ = 1, 50 do
	local g = make_ann(2, 1):get_genome()
	for _ = 1, 20 do g:add_neuron() end
	if count_hidden(g) ~= 20 or count_disabled(g) ~= 20 then short = short + 1 end
end
t:eq(short, 0, "add_neuron: 50 genomes x 20 calls all get exactly 20 splits")

-- ---- serialize / from_data round-trips disabled links ----

local saved = genome:serialize()
local saved_disabled = 0
for _, ld in ipairs(saved.links) do
	if not ld.enabled then saved_disabled = saved_disabled + 1 end
end
t:eq(saved_disabled, hidden, "serialize: writes the disabled links")

local loaded = ANN.from_genome_data(saved):get_genome()
t:eq(#loaded._links, #genome._links, "from_data: same link count")
t:eq(count_disabled(loaded), count_disabled(genome), "from_data: same disabled count")

local by_id = {}
for _, l in ipairs(loaded._links) do by_id[l:get_id()] = l end
local mismatches = 0
for _, l in ipairs(genome._links) do
	local other = by_id[l:get_id()]
	if not other or other:is_enabled() ~= l:is_enabled() then
		mismatches = mismatches + 1
	end
end
t:eq(mismatches, 0, "from_data: every link keeps its enabled state")

-- from_data on its own, with a disabled link written straight into the data:
-- the two bugs masked each other (nothing wrote a disabled link), so this
-- checks the load path without relying on add_neuron.

local data = make_ann(2, 1):get_genome():serialize()
data.links[1].enabled = false
local restored = ANN.from_genome_data(data):get_genome()
t:eq(count_disabled(restored), 1, "from_data: restores a saved disabled link")

-- ---- add_link ----
-- create_link re-sorts self._links, so the new link is not at the end: find
-- it by diffing the sets of link ids before and after the call.

local function link_ids(g)
	local ids = {}
	for _, l in ipairs(g._links) do ids[l:get_id()] = l end
	return ids
end

local function new_links(g, call)
	local before = link_ids(g)
	call()
	local added = {}
	for id, l in pairs(link_ids(g)) do
		if not before[id] then added[#added + 1] = l end
	end
	return added
end

-- A genome with hidden neurons, so forward links have somewhere to go.
local host = make_ann(3, 2):get_genome()
for _ = 1, 4 do host:add_neuron() end

local forward_added, forward_self, forward_into_input = 0, 0, 0
for _ = 1, 30 do
	for _, l in ipairs(new_links(host, function() host:add_link(0) end)) do
		forward_added = forward_added + 1
		if l:get_input_neuron():get_id() == l:get_output_neuron():get_id() then
			forward_self = forward_self + 1
		end
		if l:get_output_neuron():get_neuron_type() == "input" then
			forward_into_input = forward_into_input + 1
		end
	end
end
t:ok(forward_added > 0, "add_link: forward calls add links  (added " .. forward_added .. ")")
t:eq(forward_self, 0, "add_link: forward links never connect a neuron to itself")
t:eq(forward_into_input, 0, "add_link: forward links never end on an input neuron")

local loop_host = make_ann(3, 2):get_genome()
for _ = 1, 4 do loop_host:add_neuron() end
local loop_added, loop_bad = 0, 0
for _ = 1, 30 do
	for _, l in ipairs(new_links(loop_host, function() loop_host:add_link(1) end)) do
		loop_added = loop_added + 1
		local n = l:get_input_neuron()
		if n:get_id() ~= l:get_output_neuron():get_id() or not l:is_recurrent()
			or not n:is_loopback() or n:get_neuron_type() == "input" then
			loop_bad = loop_bad + 1
		end
	end
end
t:ok(loop_added > 0, "add_link: loopback calls add links  (added " .. loop_added .. ")")
t:eq(loop_bad, 0, "add_link: loopbacks are recurrent self-links on marked, non-input neurons")

-- ---- get_compatibility_score (BUCKLAND, 387) ----
-- score = excess/longest + disjoint/longest + 0.4 * weight_difference/matched,
-- with excess and disjoint factors of 1. Since both factors are 1, the score
-- only needs the count of UNMATCHED genes, which a set comparison of gene ids
-- gives independently of the implementation's walk. Neurons and links are
-- matched within their own lists; weight difference sums |activation_response|
-- differences for neurons and |weight| differences for links.

local function expected_score(a, b)
	local unmatched, matched, weight_difference = 0, 0, 0
	local function walk(list_a, list_b, value)
		local by_id = {}
		for _, g in ipairs(list_b) do by_id[g:get_id()] = g end
		local seen = {}
		for _, g in ipairs(list_a) do
			local other = by_id[g:get_id()]
			if other then
				matched = matched + 1
				weight_difference = weight_difference + math.abs(value(g) - value(other))
				seen[g:get_id()] = true
			else
				unmatched = unmatched + 1
			end
		end
		for _, g in ipairs(list_b) do
			if not seen[g:get_id()] then unmatched = unmatched + 1 end
		end
	end
	walk(a._neurons, b._neurons, function(g) return g:get_activation_response() end)
	walk(a._links, b._links, function(g) return g:get_weight() end)
	local longest = math.max(a:get_gene_count(), b:get_gene_count())
	local weight_term = matched > 0 and 0.4 * weight_difference / matched or 0
	return unmatched / longest + weight_term
end

local function close(x, y) return math.abs(x - y) < 1e-9 end

local base = make_ann(3, 2):get_genome()
t:eq(base:get_compatibility_score(base), 0, "compatibility: a genome scores 0 against itself")

local grown = make_ann(3, 2):get_genome()
for _ = 1, 6 do grown:add_neuron(); grown:add_link(0) end
for _, l in ipairs(grown._links) do l:mutate(1, 0.2) end

local got, want = base:get_compatibility_score(grown), expected_score(base, grown)
t:ok(close(got, want), string.format("compatibility: matches Buckland's formula  (got %.6f, want %.6f)", got, want))
t:ok(close(got, grown:get_compatibility_score(base)), "compatibility: symmetric")

-- A much bigger genome: mostly excess genes, which must be normalised by the
-- longest genome rather than counted raw (the old formula grew by ~1 per gene).
local big = make_ann(3, 2):get_genome()
for _ = 1, 30 do big:add_neuron(); big:add_link(0) end
got, want = base:get_compatibility_score(big), expected_score(base, big)
t:ok(close(got, want) and got < 2,
	string.format("compatibility: excess is normalised, not counted raw  (got %.4f, want %.4f)", got, want))

-- Two genomes that share no gene: the weight term must be 0, not 0/0 = NaN.
local disjoint_data = base:serialize()
for _, nd in ipairs(disjoint_data.neurons) do nd.id = nd.id + 100000 end
for _, ld in ipairs(disjoint_data.links) do
	ld.id = ld.id + 100000
	ld.input_neuron_id = ld.input_neuron_id + 100000
	ld.output_neuron_id = ld.output_neuron_id + 100000
end
local stranger = ANN.from_genome_data(disjoint_data):get_genome()
local s = base:get_compatibility_score(stranger)
t:ok(s == s, "compatibility: no shared genes gives a number, not NaN  (got " .. tostring(s) .. ")")
t:ok(close(s, 2), string.format("compatibility: no shared genes scores 2  (got %s)", tostring(s)))

return t:summary()
