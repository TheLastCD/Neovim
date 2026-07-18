local M = {}

local function run_cmd(args)
	local cmd = table.concat(args, " ")
	local out = vim.fn.systemlist(cmd)
	local code = vim.v.shell_error
	return code, out
end

local function list_toolbox_containers()
	if vim.fn.executable('toolbox') == 1 then
		local code, out = run_cmd({ 'toolbox', 'list' })
		if code == 0 and #out > 0 then
			local names = {}
			for _, line in ipairs(out) do
				line = vim.trim(line)
				if line ~= '' and not line:match('^NAME') then
					local name = vim.split(line, '%s+')[1]
					table.insert(names, name)
				end
			end
			return names
		end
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

local function find_matching_toolbox(info)
	local candidates = {}
	if not info then return {} end
	if info.containerName then table.insert(candidates, info.containerName) end
	if info.name then table.insert(candidates, info.name) end
	if info.image then table.insert(candidates, info.image) end
	if info.service then table.insert(candidates, info.service) end

	local running = list_toolbox_containers()
	local matches = {}
	for _, r in ipairs(running) do
		for _, c in ipairs(candidates) do
			if c and c ~= '' and (r:match(c) or r:match(vim.pesc(c))) then table.insert(matches, r); break end
		end
	end
	return matches
end

local function sanitize_name(name)
	return name:gsub('%s+', '_')
end

local function make_wrapper_toolbox(container)
	local data = vim.fn.stdpath('data')
	local dir = data .. '/toolbox_hosts'
	if vim.fn.isdirectory(dir) == 0 then vim.fn.mkdir(dir, 'p') end
	local safe = sanitize_name(container)
	local fname = string.format('%s/host_%s.sh', dir, safe)
	local content = string.format('#!/bin/sh\nexec toolbox run %q python3 -u -m pynvim "$@"\n', container)
	local f = io.open(fname, 'w')
	if not f then return nil, 'failed to write wrapper' end
	f:write(content)
	f:close()
	vim.fn.system({ 'chmod', '+x', fname })
	if vim.v.shell_error ~= 0 then return nil, 'failed to chmod wrapper' end
	return fname
end

local function ensure_pynvim_toolbox(container)
	if vim.fn.executable('toolbox') == 1 then
		vim.notify('Installing pynvim inside toolbox container (may prompt)...', vim.log.levels.INFO)
		vim.fn.jobstart({ 'toolbox', 'run', container, 'python3', '-m', 'pip', 'install', '--user', 'pynvim' }, { detach = false })
		return
	end
	vim.notify('Cannot install pynvim: toolbox not found', vim.log.levels.ERROR)
end

function M.setup()
	vim.api.nvim_create_user_command('ToolboxContainerList', function()
		local names = list_toolbox_containers()
		if #names == 0 then
			vim.notify('No toolbox containers found', vim.log.levels.WARN)
			return
		end
		vim.notify('Toolbox containers:\n' .. table.concat(names, '\n'), vim.log.levels.INFO)
	end, {})

	vim.api.nvim_create_user_command('ToolboxContainerUse', function(opts)
		local names = list_toolbox_containers()
		if #names == 0 then vim.notify('No toolbox containers available', vim.log.levels.WARN); return end
		local chosen = opts.args
		local function on_choice(choice)
			if not choice or choice == '' then vim.notify('No container selected', vim.log.levels.WARN); return end
			local wrapper, err = make_wrapper_toolbox(choice)
			if not wrapper then vim.notify('Failed to create wrapper: ' .. (err or 'unknown'), vim.log.levels.ERROR); return end
			vim.g.python3_host_prog = wrapper
			vim.notify('Set python3_host_prog to ' .. wrapper, vim.log.levels.INFO)
		end
		if chosen ~= '' then on_choice(chosen); return end
		if vim.ui and vim.ui.select then
			vim.ui.select(names, { prompt = 'Select toolbox container for Python host' }, function(item) on_choice(item) end)
		else
			on_choice(names[1])
		end
	end, { nargs = '?', complete = function() return list_toolbox_containers() end })

	vim.api.nvim_create_user_command('ToolboxContainerInstallPynvim', function(opts)
		local container = opts.args
		if container == '' then vim.notify('Usage: ToolboxContainerInstallPynvim <container>', vim.log.levels.ERROR); return end
		ensure_pynvim_toolbox(container)
	end, { nargs = 1, complete = function() return list_toolbox_containers() end })

	vim.api.nvim_create_user_command('ToolboxContainerUseDevcontainer', function()
		local devfile = find_devcontainer_file()
		if not devfile then vim.notify('No devcontainer json found in project tree', vim.log.levels.WARN); return end
		local info = parse_devcontainer_json(devfile)
		if not info then vim.notify('Failed to parse ' .. devfile, vim.log.levels.ERROR); return end
		local matches = find_matching_toolbox(info)
		if #matches == 0 then
			vim.notify('No running toolbox container matching devcontainer fields', vim.log.levels.WARN)
			return
		end
		local chosen = matches[1]
		local wrapper, err = make_wrapper_toolbox(chosen)
		if not wrapper then vim.notify('Failed to create wrapper: ' .. (err or 'unknown'), vim.log.levels.ERROR); return end
		vim.g.python3_host_prog = wrapper
		vim.notify('Set python3_host_prog to ' .. wrapper .. ' (container: ' .. chosen .. ')', vim.log.levels.INFO)
	end, { nargs = 0 })
end

return M
