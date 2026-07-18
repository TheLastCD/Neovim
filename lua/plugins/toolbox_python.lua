local M = {}

local function run_cmd(args)
  local cmd = table.concat(args, " ")
  local out = vim.fn.systemlist(cmd)
  local code = vim.v.shell_error
  return code, out
end

local function list_containers()
  -- Prefer returning container *names*.
  if vim.fn.executable('toolbox') == 1 then
    local ok, out = run_cmd({ 'toolbox', 'list' })
    if ok == 0 and #out > 0 then
      local names = {}
      local in_containers = false
      for _, line in ipairs(out) do
        line = vim.trim(line)
        if line == '' then in_containers = false end
        if line:match('^CONTAINER ID') then in_containers = true; goto continue end
        if in_containers then
          -- toolbox shows: CONTAINER ID  CONTAINER NAME  CREATED ...
          local parts = vim.split(line, '%s+')
          local name = parts[2] or parts[1]
          if name and name ~= '' then table.insert(names, name) end
        end
        ::continue::
      end
      if #names > 0 then return names end
    end
  end
  if vim.fn.executable('podman') == 1 then
    local ok, out = run_cmd({ 'podman', 'ps', '--format', '{{.Names}}' })
    if ok == 0 and #out > 0 then return out end
  end
  if vim.fn.executable('docker') == 1 then
    local ok, out = run_cmd({ 'docker', 'ps', '--format', '{{.Names}}' })
    if ok == 0 and #out > 0 then return out end
  end
  return {}
end

local function find_devcontainer_file()
  local cwd = vim.fn.getcwd()
  local path = cwd
  while path and path ~= '/' and path ~= '.' do
    local cand1 = path .. '/.devcontainer/devcontainer.json'
    local cand2 = path .. '/.devcontainer.json'
    if vim.fn.filereadable(cand1) == 1 then return cand1 end
    if vim.fn.filereadable(cand2) == 1 then return cand2 end
    local parent = vim.fn.fnamemodify(path, ':h')
    if parent == path then break end
    path = parent
  end
  return nil
end

local function parse_devcontainer_json(filepath)
  local lines = vim.fn.readfile(filepath)
  if not lines or #lines == 0 then return nil end
  local ok, tbl = pcall(vim.fn.json_decode, table.concat(lines, '\n'))
  if not ok then return nil end
  return tbl
end

local function find_running_container_by_devcontainer(info)
  local candidates = {}
  if not info then return candidates end
  if info.containerName then table.insert(candidates, info.containerName) end
  if info.name then table.insert(candidates, info.name) end
  if info.image then table.insert(candidates, info.image) end
  if info.service then table.insert(candidates, info.service) end

  local running = {}
  if vim.fn.executable('podman') == 1 then
    local code, out = run_cmd({ 'podman', 'ps', '--format', '{{.Names}}' })
    if code == 0 then
      for _, n in ipairs(out) do table.insert(running, n) end
    end
  end
  if #running == 0 and vim.fn.executable('docker') == 1 then
    local code, out = run_cmd({ 'docker', 'ps', '--format', '{{.Names}}' })
    if code == 0 then for _, n in ipairs(out) do table.insert(running, n) end end
  end

  local matches = {}
  for _, r in ipairs(running) do
    for _, c in ipairs(candidates) do
      if r:match(c) or r:match(vim.pesc(c)) then table.insert(matches, r); break end
    end
  end
  return matches
end

local function make_wrapper(container)
  local data = vim.fn.stdpath('data')
  local dir = data .. '/toolbox_python_hosts'
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, 'p')
  end
  local fname = string.format('%s/host_%s.sh', dir, container)
  local use_toolbox = vim.fn.executable('toolbox') == 1
  local use_podman = vim.fn.executable('podman') == 1
  local content
  if use_toolbox then
    content = string.format('#!/bin/sh\nexec toolbox run %q python3 -u -m pynvim "$@"\n', container)
  elseif use_podman then
    content = string.format('#!/bin/sh\nexec podman exec -i %q python3 -u -m pynvim "$@"\n', container)
  else
    return nil, 'neither toolbox nor podman found on PATH'
  end
  local f = io.open(fname, 'w')
  if not f then return nil, 'failed to write wrapper' end
  f:write(content)
  f:close()
  vim.fn.system({ 'chmod', '+x', fname })
  if vim.v.shell_error ~= 0 then return nil, 'failed to chmod wrapper' end
  return fname
end

local function ensure_pynvim(container)
  -- attempt to install pynvim inside the container using pip --user
  if vim.fn.executable('toolbox') == 1 then
    vim.notify('Installing pynvim inside toolbox (may prompt)...', vim.log.levels.INFO)
    vim.fn.jobstart({ 'toolbox', 'run', container, 'python3', '-m', 'pip', 'install', '--user', 'pynvim' }, { detach = false })
    return
  end
  if vim.fn.executable('podman') == 1 then
    vim.notify('Installing pynvim inside podman container (may prompt)...', vim.log.levels.INFO)
    vim.fn.jobstart({ 'podman', 'exec', '-i', container, 'python3', '-m', 'pip', 'install', '--user', 'pynvim' }, { detach = false })
    return
  end
  vim.notify('Cannot install pynvim: neither toolbox nor podman found', vim.log.levels.ERROR)
end

function M.setup()
  vim.api.nvim_create_user_command('ToolboxPythonList', function()
    local names = list_containers()
    if #names == 0 then
      vim.notify('No toolbox/podman containers found', vim.log.levels.WARN)
      return
    end
    vim.notify('Containers:\n' .. table.concat(names, '\n'), vim.log.levels.INFO)
  end, {})

  vim.api.nvim_create_user_command('ToolboxPythonUse', function(opts)
    local names = list_containers()
    if #names == 0 then
      vim.notify('No containers available', vim.log.levels.WARN)
      return
    end
    local chosen = opts.args
    local function on_choice(choice)
      if not choice or choice == '' then
        vim.notify('No container selected', vim.log.levels.WARN)
        return
      end
      local wrapper, err = make_wrapper(choice)
      if not wrapper then
        vim.notify('Failed to create wrapper: ' .. (err or 'unknown'), vim.log.levels.ERROR)
        return
      end
      vim.g.python3_host_prog = wrapper
      vim.notify('Set python3_host_prog to ' .. wrapper, vim.log.levels.INFO)
    end
    if chosen ~= '' then
      on_choice(chosen)
      return
    end
    if vim.ui and vim.ui.select then
      vim.ui.select(names, { prompt = 'Select container for Python host' }, function(item) on_choice(item) end)
    else
      -- fallback: pick first
      on_choice(names[1])
    end
  end, { nargs = '?', complete = function() return list_containers() end })

  vim.api.nvim_create_user_command('ToolboxPythonInstallPynvim', function(opts)
    local container = opts.args
    if container == '' then
      vim.notify('Usage: ToolboxPythonInstallPynvim <container>', vim.log.levels.ERROR)
      return
    end
    ensure_pynvim(container)
  end, { nargs = 1, complete = function() return list_containers() end })

  vim.api.nvim_create_user_command('ToolboxPythonUseDevcontainer', function(opts)
    local devfile = find_devcontainer_file()
    if not devfile then
      vim.notify('No devcontainer json found in project tree', vim.log.levels.WARN)
      return
    end
    local info = parse_devcontainer_json(devfile)
    if not info then
      vim.notify('Failed to parse ' .. devfile, vim.log.levels.ERROR)
      return
    end
    local matches = find_running_container_by_devcontainer(info)
    if #matches == 0 then
      if vim.fn.executable('devcontainer') == 1 then
        vim.notify('Starting devcontainer via `devcontainer up` — please wait', vim.log.levels.INFO)
        vim.fn.jobstart({ 'devcontainer', 'up', '--workspace-folder', vim.fn.fnamemodify(devfile, ':h') }, { detach = true })
        vim.notify('Run :ToolboxPythonUseDevcontainer again after the container is up', vim.log.levels.INFO)
        return
      end
      vim.notify('No running container found matching devcontainer fields', vim.log.levels.WARN)
      return
    end
    local chosen = matches[1]
    local wrapper, err = make_wrapper(chosen)
    if not wrapper then
      vim.notify('Failed to create wrapper: ' .. (err or 'unknown'), vim.log.levels.ERROR)
      return
    end
    vim.g.python3_host_prog = wrapper
    vim.notify('Set python3_host_prog to ' .. wrapper .. ' (container: ' .. chosen .. ')', vim.log.levels.INFO)
  end, { nargs = 0 })

  -- Detect current container by hostname matching podman/docker IDs or names
  local function detect_current_container()
    local ok, out = pcall(vim.fn.systemlist, 'hostname')
    local host = nil
    if ok and out and #out > 0 then host = vim.trim(out[1]) end
    if not host or host == '' then return nil end
    if vim.fn.executable('podman') == 1 then
      local code, lines = run_cmd({ 'podman', 'ps', '--no-trunc', '--format', '{{.ID}} {{.Names}}' })
      if code == 0 then
        for _, l in ipairs(lines) do
          local id, name = l:match('^(%S+)%s+(%S+)')
          if id and name then
            if host == id or id:sub(1, #host) == host or host == name then return name end
          end
        end
      end
    end
    if vim.fn.executable('docker') == 1 then
      local code, lines = run_cmd({ 'docker', 'ps', '--no-trunc', '--format', '{{.ID}} {{.Names}}' })
      if code == 0 then
        for _, l in ipairs(lines) do
          local id, name = l:match('^(%S+)%s+(%S+)')
          if id and name then
            if host == id or id:sub(1, #host) == host or host == name then return name end
          end
        end
      end
    end
    return nil
  end

  local function run_command_capture(cmd_tbl)
    local out_lines = {}
    local err_lines = {}
    local jid = vim.fn.jobstart(cmd_tbl, {
      stdout_buffered = true,
      stderr_buffered = true,
      on_stdout = function(_, data)
        if data then for _, l in ipairs(data) do if l ~= '' then table.insert(out_lines, l) end end end
      end,
      on_stderr = function(_, data)
        if data then for _, l in ipairs(data) do if l ~= '' then table.insert(err_lines, l) end end end
      end,
      on_exit = function()
        local qfl = {}
        for _, l in ipairs(out_lines) do table.insert(qfl, { text = l }) end
        for _, l in ipairs(err_lines) do table.insert(qfl, { text = l }) end
        if #qfl > 0 then
          vim.fn.setqflist({}, 'r', { title = 'Toolbox Build', items = qfl })
          vim.cmd('copen')
        else
          vim.notify('Build finished with no output', vim.log.levels.INFO)
        end
      end,
    })
    if jid <= 0 then vim.notify('Failed to start job', vim.log.levels.ERROR) end
  end

  local function run_build_in_container(container, args_tbl, cmd_name)
    local cwd = vim.fn.getcwd()
    cmd_name = cmd_name or 'make'
    local build_cmd
    if not args_tbl or #args_tbl == 0 then
      build_cmd = cmd_name
    else
      if args_tbl[1] == cmd_name then
        build_cmd = table.concat(args_tbl, ' ')
      elseif args_tbl[1]:sub(1,1) == '-' then
        build_cmd = cmd_name .. ' ' .. table.concat(args_tbl, ' ')
      else
        if #args_tbl == 1 then
          build_cmd = cmd_name .. ' ' .. args_tbl[1]
        else
          build_cmd = table.concat(args_tbl, ' ')
        end
      end
    end
    -- Prefer using podman exec if the container is running
    if container and container ~= '' and vim.fn.executable('podman') == 1 then
      local code, running = run_cmd({ 'podman', 'ps', '--format', '{{.Names}}' })
      if code == 0 and running then
        for _, n in ipairs(running) do
          if n == container then
            local cmd = { 'podman', 'exec', '-i', container, 'bash', '-lc', 'cd ' .. vim.fn.shellescape(cwd) .. ' && ' .. build_cmd }
            run_command_capture(cmd)
            return
          end
        end
      end
    end
    -- Fallback: use toolbox run if available
    if container and container ~= '' and vim.fn.executable('toolbox') == 1 then
      local cmd = { 'toolbox', 'run', container, 'bash', '-lc', 'cd ' .. vim.fn.shellescape(cwd) .. ' && ' .. build_cmd }
      run_command_capture(cmd)
      return
    end
    -- fallback: run locally
    local cmd = { 'bash', '-lc', 'cd ' .. vim.fn.shellescape(cwd) .. ' && ' .. build_cmd }
    run_command_capture(cmd)
  end

  vim.api.nvim_create_user_command('ToolboxBuild', function(opts)
    local args = opts.fargs or {}
    local container = nil
    -- if first arg is a running container, use it
    if #args > 0 then
      local names = list_containers()
      for i, n in ipairs(names) do if n == args[1] then container = args[1]; table.remove(args, 1); break end end
    end
    if not container then
      -- try detect running devcontainer match
      local devfile = find_devcontainer_file()
      if devfile then
        local info = parse_devcontainer_json(devfile)
        if info then
          local matches = find_running_container_by_devcontainer(info)
          if matches and #matches > 0 then container = matches[1] end
        end
      end
    end
    if not container then
      -- if exactly one toolbox container, use it
      local names = list_containers()
      if #names == 1 then container = names[1] end
    end
    -- if still no container, but running inside one, detect and run locally (hosted build)
    local inside = detect_current_container()
    if inside then
      -- run local command (we are already inside)
      run_build_in_container(nil, args)
      return
    end
    run_build_in_container(container, args, 'make')
  end, { nargs = '*', complete = function() return list_containers() end })

  local function complete_make_args(_, _, _)
    local suggestions = {}
    for _, n in ipairs(list_containers()) do table.insert(suggestions, n) end
    local mf = vim.fn.getcwd() .. '/Makefile'
    if vim.fn.filereadable(mf) == 1 then
      for _, l in ipairs(vim.fn.readfile(mf)) do
        local t = l:match('^([%w%-%._]+):')
        if t and #t > 0 then table.insert(suggestions, t) end
      end
    end
    table.insert(suggestions, '-j')
    table.insert(suggestions, '-j4')
    table.insert(suggestions, '-j8')
    return suggestions
  end

  vim.api.nvim_create_user_command('ToolboxMake', function(opts)
    local args = opts.fargs or {}
    if #args == 0 then args = {} end
    -- If first arg looks like a container name, treat it as container and run directly
    if #args > 0 then
      local cand = args[1]
      if cand:match('^[%w%-%_]+$') then
        local names = list_containers()
        local is_name = false
        for _, n in ipairs(names) do if n == cand then is_name = true; break end end
        if is_name then
          table.remove(args, 1)
          run_build_in_container(cand, args, 'make')
          return
        end
      end
    end
    vim.cmd('redraw')
    vim.api.nvim_command('ToolboxBuild ' .. table.concat(args, ' '))
  end, { nargs = '*' , complete = complete_make_args })

  local function complete_scons_args(_, _, _)
    local suggestions = {}
    for _, n in ipairs(list_containers()) do table.insert(suggestions, n) end
    -- SCons targets are often just file names; include common flags
    table.insert(suggestions, '-j')
    table.insert(suggestions, '-j4')
    table.insert(suggestions, '-j8')
    return suggestions
  end

  vim.api.nvim_create_user_command('ToolboxScons', function(opts)
    local args = opts.fargs or {}
    if #args == 0 then args = {} end
    if #args > 0 then
      local cand = args[1]
      if cand:match('^[%w%-%_]+$') then
        local names = list_containers()
        local is_name = false
        for _, n in ipairs(names) do if n == cand then is_name = true; break end end
        if is_name then
          table.remove(args, 1)
          run_build_in_container(cand, args, 'scons')
          return
        end
      end
    end
    vim.cmd('redraw')
    vim.api.nvim_command('ToolboxBuild ' .. table.concat(args, ' '))
  end, { nargs = '*' , complete = complete_scons_args })


  
end

return M
