local cst = require("@lute/syntax/mutablecst")

local parser = require("@lute/syntax/parser")
local printer = require("@std/syntax/printer")
local visitor = require("@std/syntax/visitor")

local codemod = require("./lib/types")
local sourcemap = require("./require-resolver/sourcemap")
local requireTracer = require("./require-resolver/tracer")
local fileResolver = require("./require-resolver/resolver")

local TrackReferences = require("@self/TrackReferences")
local isFlagModule = require("@self/matchers/isFlagModule")
local modified = require("@self/modified")
local simplifyExpression = require("@self/simplifyExpression")
local simplifyBlock = require("@self/simplifyBlock")

--- Global cache for sourcemap data
local SourcemapData: sourcemap.SourcemapData? = nil

local function inplaceReplace(old: cst.CstExpr, new: cst.CstExpr, references: TrackReferences.TrackReferences)
	if old == new then
		return
	end

	-- We abuse the fact that everything is table references, and inplace change the old node into the new one
	-- TODO: we should probably make mutability more explicit
	table.clear(old)

	for k, v in new do
		old[k] = v
	end

	-- Since `new` expr is now replacing `old`, we need to update the references mapping as it works
	-- based on table pointer equality
	references._expressions[old] = references._expressions[new]
	references._simplifiedBinaries[old] = references._simplifiedBinaries[new]

	modified.setModified(old)
end

type Options = {
	flag: string,
	value: boolean,
	--- Path to a sourcemap file to resolve virtual requires.
	--- If not provided, defaults to an empty string
	sourcemap: string,
}

local function initialize(ctx: codemod.InitializationContext<Options>)
	print(`Removing {ctx.options.flag} as {ctx.options.value}`)

	-- Populate sourcemap data on first codemod execution
	if ctx.options.sourcemap ~= "" then
		print(`Parsing sourcemap at {ctx.options.sourcemap}`)
		SourcemapData = sourcemap.parseSourcemap(ctx.options.sourcemap)
	end
end

local function transform(ctx: codemod.Context<Options>)
	local result = parser.parseMutable(ctx.source)
	local block = result.root

	local requireInfo = requireTracer.traceRequires(block, ctx.path, fileResolver.createFileResolver(SourcemapData))
	local references = TrackReferences.new(ctx.options.flag, ctx.options.value, requireInfo, SourcemapData)
	references:visit(block)

	-- Early check: if is a flag module, mark for deletion
	if isFlagModule(block, ctx.options.flag) then
		return codemod.DELETION_MARKER
	end

	-- Early check: avoid reprinting files that have no references to the flag
	if not references:hasReferences() then
		return ctx.source
	end

	local flagVisitor = visitor.create()

	local simplifyCtx = {
		flagName = ctx.options.flag,
		flagValue = ctx.options.value,
		references = references,
	}

	-- TODO: might want to double check the complexity here, since `simplifyExpression` is also recursive
	-- do we end up simplifying it twice?
	flagVisitor.visitExprEnd = function(expression: cst.CstExpr)
		local newExpression = simplifyExpression(expression, simplifyCtx)
		inplaceReplace(expression, newExpression, references)
	end

	flagVisitor.visitStatBlockEnd = function(block)
		local newBlock = simplifyBlock(block, simplifyCtx)
		block.statements = newBlock.statements
	end

	visitor.visitBlock(block, flagVisitor)

	return printer.printFile({ root = block, eof = result.eof })
end

return {
	options = {
		{ name = "flag", kind = "string" },
		{ name = "value", kind = "boolean", default = true },
		{ name = "sourcemap", kind = "string", default = "" },
	},
	initialize = initialize,
	transform = transform,
}
