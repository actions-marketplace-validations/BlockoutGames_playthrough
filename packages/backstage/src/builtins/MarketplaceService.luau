--!strict
-- MarketplaceService in a stage. Keeps: the ProcessReceipt the code assigns, which
-- stage:purchase(player, productId) calls with Roblox's receipt (PlayerId, PlaceIdWherePurchased,
-- PurchaseId, ProductId, CurrencyType Robux, CurrencySpent 0, ProductPurchaseChannel
-- InExperience). A receipt not granted (NotProcessedYet, an error, or no ProcessReceipt) stays
-- pending and is offered again, with the same PurchaseId, when that user joins again; an error
-- is an "error" line in stage:output, as Roblox logs it. PromptPurchase, PromptProductPurchase,
-- PromptGamePassPurchase, PromptSubscriptionPurchase and PromptBundlePurchase do nothing, so a
-- stub spies on them, and their Finished events fire when the spec fires them. Does not claim
-- prices, ownership, product info or Roblox's retry timing (stub those).

local roblox: any = require("@lune/roblox")
local Engine = require("../engine")
local datatypes = require("../datatypes")

export type Api = {
	purchase: (player: any, productId: number) -> any, -- the decision, or nil while it runs
	rejoined: (player: any) -> (),
}

return function(engine: Engine.Engine): Api
	local membrane, scheduler = engine.membrane, engine.scheduler
	local service = engine.service("MarketplaceService")
	local pending: { [number]: { any } } = {} -- receipts not granted, by user id
	local purchases = 0

	local function prompt() end
	engine.builtin("MarketplaceService", {
		PromptPurchase = prompt,
		PromptProductPurchase = prompt,
		PromptGamePassPurchase = prompt,
		PromptSubscriptionPurchase = prompt,
		PromptBundlePurchase = prompt,
	})

	-- Offers `receipt` to ProcessReceipt in a stage thread; the decision, once it has answered.
	local function offer(receipt: any): any
		local decision = nil
		scheduler.spawn(function()
			local callback = membrane.callback(service, "ProcessReceipt")
			local ok, answer = pcall(function(): any
				return if callback then callback(table.clone(receipt)) else nil
			end)
			if not ok then
				table.insert(engine.output, { kind = "error", text = tostring(answer) })
			end
			decision = if ok then datatypes.real(answer) else roblox.Enum.ProductPurchaseDecision.NotProcessedYet
			if decision ~= roblox.Enum.ProductPurchaseDecision.PurchaseGranted then
				local list = pending[receipt.PlayerId] or {}
				pending[receipt.PlayerId] = list
				table.insert(list, receipt)
			end
		end)
		return decision
	end

	return {
		purchase = function(player: any, productId: number): any
			assert(engine.side == "server", "stage:purchase is for a server stage")
			purchases += 1
			return offer({
				PlayerId = player.UserId,
				PlaceIdWherePurchased = engine.game.PlaceId,
				PurchaseId = string.format("%08x-0000-4000-8000-%012x", purchases, productId),
				ProductId = productId,
				CurrencyType = datatypes.standIn(roblox.Enum.CurrencyType.Robux),
				CurrencySpent = 0,
				ProductPurchaseChannel = datatypes.standIn(roblox.Enum.ProductPurchaseChannel.InExperience),
			})
		end,
		rejoined = function(player: any)
			local list = pending[player.UserId]
			pending[player.UserId] = nil
			for _, receipt in (list or {}) :: { any } do
				offer(receipt)
			end
		end,
	}
end
