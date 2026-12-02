local t = require("tests.t")
local lp = require("scripts.lp")

t.test("lp: the least cost that meets the equations", function()
  -- x1 + x2 = 4, x1 - x3 = 1, minimize x2 + 2 x3: x1 = 1, x2 = 3 costs 3; x1 = 4, x3 = 3 costs 6
  local x = lp.minimize({ 0, 1, 2 }, { { [1] = 1, [2] = 1 }, { [1] = 1, [3] = -1 } }, { 4, 1 }, 3)
  t.near(x[1], 1) t.near(x[2], 3) t.near(x[3], 0)
  -- with x3 cheaper than x2 the other vertex wins
  x = lp.minimize({ 0, 3, 1 }, { { [1] = 1, [2] = 1 }, { [1] = 1, [3] = -1 } }, { 4, 1 }, 3)
  t.near(x[1], 4) t.near(x[2], 0) t.near(x[3], 3)
  -- infeasible: x1 = -1
  local none, _, why = lp.minimize({ 0 }, { { [1] = 1 } }, { -1 }, 1)
  t.eq(none, nil)
  t.eq(why, "infeasible")
  -- out of pivots: no answer, and it says so
  none, _, why = lp.minimize({ 0, 1, 2 }, { { [1] = 1, [2] = 1 }, { [1] = 1, [3] = -1 } }, { 4, 1 }, 3, 0)
  t.eq(none, nil)
  t.eq(why, "pivots")
  -- a negative right-hand side that is fine: -x1 = -2
  x = lp.minimize({ 1 }, { { [1] = -1 } }, { -2 }, 1)
  t.near(x[1], 2)
end)

t.test("lp: degenerate and redundant rows", function()
  -- x1 + x2 = 2 twice; minimize x1: x2 = 2
  local x = lp.minimize({ 1, 0 }, { { [1] = 1, [2] = 1 }, { [1] = 1, [2] = 1 } }, { 2, 2 }, 2)
  t.near(x[1], 0) t.near(x[2], 2)
  -- 0 = 0
  x = lp.minimize({ 1 }, { {} }, { 0 }, 1)
  t.near(x[1], 0)
end)

t.test("lp: stages are a strict order, whatever the rates", function()
  -- one unit of x1 does what 5000 of x2 do: x1 + x2 / 5000 = 1
  local A, b = { { [1] = 1, [2] = 1 / 5000 } }, { 1 }
  -- as weights, 1000 to 1, the dear column wins: 1000 < 5000
  local x = lp.minimize({ 1000, 1 }, A, b, 2)
  t.near(x[1], 1) t.near(x[2], 0)
  -- as stages, x1 only when nothing else does
  x = lp.minimize_stages({ { [1] = 1 }, { [2] = 1 } }, A, b, 2)
  t.near(x[1], 0) t.near(x[2], 5000)
  -- ... and it does when x2 can't: x2 is capped at 2500 (x2 + x3 = 2500)
  x = lp.minimize_stages({ { [1] = 1 }, { [2] = 1 } }, { { [1] = 1, [2] = 1 / 5000 }, { [2] = 1, [3] = 1 } }, { 1, 2500 }, 3)
  t.near(x[1], 0.5) t.near(x[2], 2500)
end)

t.test("lp: a later stage chooses among an earlier one's optima only", function()
  -- x1 + x2 + x3 = 10; stage 1: x3 (0 at best, x1 and x2 are free to share the 10);
  -- stage 2 prefers x2 over x1: x2 = 10
  local A, b = { { [1] = 1, [2] = 1, [3] = 1 } }, { 10 }
  local x = lp.minimize_stages({ { [3] = 1 }, { [1] = 2, [2] = 1 } }, A, b, 3)
  t.near(x[1], 0) t.near(x[2], 10) t.near(x[3], 0)
  -- a later stage can't buy its optimum with an earlier one's cost: stage 2 would like
  -- everything on x3 (cost 0 there), stage 1 forbids it
  x = lp.minimize_stages({ { [3] = 1 }, { [1] = 1, [2] = 1 } }, A, b, 3)
  t.near(x[3], 0)
  t.near(x[1] + x[2], 10)
  -- a stage at 0 everywhere holds its columns at 0 for the next: x1 = x2 (row 2), stage 1
  -- wants x1 = 0, so stage 2 (which would take x2 over x3) is left x3
  x = lp.minimize_stages({ { [1] = 1 }, { [3] = 1 } }, { { [2] = 1, [3] = 1 }, { [1] = 1, [2] = -1 } }, { 4, 0 }, 3)
  t.near(x[1], 0) t.near(x[2], 0) t.near(x[3], 4)
  -- no stages, or a stage of zeros: any answer that meets the rows
  x = lp.minimize_stages({}, A, b, 3)
  t.near(x[1] + x[2] + x[3], 10)
  x = lp.minimize_stages({ {}, { [1] = 1 } }, A, b, 3)
  t.near(x[1], 0)
end)

t.test("lp: stages share the pivots and the work allowed, and one vector is one stage", function()
  local A, b = { { [1] = 1, [2] = 1 }, { [1] = 1, [3] = -1 } }, { 4, 1 }
  local x, pivots, why, work = lp.minimize_stages({ { [2] = 1, [3] = 2 } }, A, b, 3)
  local y, pivots1, why1, work1 = lp.minimize({ 0, 1, 2 }, A, b, 3)
  t.eq(why, nil) t.eq(why1, nil)
  t.eq(pivots, pivots1) t.eq(work, work1)
  for j = 1, 3 do t.near(x[j], y[j]) end
  local none
  none, _, why = lp.minimize_stages({ { [2] = 1 }, { [3] = 1 } }, A, b, 3, nil, 1)
  t.eq(none, nil)
  t.eq(why, "work")
  none, _, why = lp.minimize_stages({ { [2] = 1 }, { [3] = 1 } }, A, b, 3, 0)
  t.eq(none, nil)
  t.eq(why, "pivots")
end)
