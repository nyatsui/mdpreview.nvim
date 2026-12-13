local spec_files = { 'tests/mdpreview_spec.lua' }

local passed, failed = 0, 0

local function assert_eq(a, b, msg)
  if a ~= b then
    error(string.format('%s: expected %s, got %s', msg or 'assert_eq', vim.inspect(b), vim.inspect(a)), 2)
  end
end

local function assert_true(v, msg)
  if not v then
    error(msg or 'expected truthy value', 2)
  end
end

local function run_test(name, fn)
  local ok, err = pcall(fn, { eq = assert_eq, ok = assert_true })
  if ok then
    passed = passed + 1
    io.write(string.format('  PASS  %s\n', name))
  else
    failed = failed + 1
    io.write(string.format('  FAIL  %s\n        %s\n', name, tostring(err)))
  end
end

for _, path in ipairs(spec_files) do
  local chunk = assert(loadfile(path))
  local suite = chunk()
  for _, case in ipairs(suite) do
    run_test(case.name, case.fn)
  end
end

io.write(string.format('\nTotal: %d passed, %d failed\n', passed, failed))
if failed > 0 then
  vim.cmd('cq 1')
end
