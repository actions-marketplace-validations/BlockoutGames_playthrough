--!strict
-- The globals code on a stage sees, for tests/backstage to call as that code would.
return {
	typeof = typeof,
	task = task,
	os = os,
	DateTime = DateTime,
	require = require,
	settings = settings,
	plugin = plugin,
	DockWidgetPluginGuiInfo = DockWidgetPluginGuiInfo,
	Enum = Enum,
	Vector3 = Vector3,
	Font = Font,
	TweenInfo = TweenInfo,
	RaycastParams = RaycastParams,
	OverlapParams = OverlapParams,
	Random = Random,
	UserSettings = UserSettings,
	FloatCurveKey = FloatCurveKey,
	Path2DControlPoint = Path2DControlPoint,
	Content = Content,
	UDim2 = UDim2,
}
