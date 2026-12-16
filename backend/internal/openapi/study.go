package openapi

import "strings"

func addStudyPaths(paths map[string]any) {
	endpoints := []struct{ path, method, summary string }{
		{"questions", "get", "查询学科题库；支持 subject_id、course_id、chapter、question_type、wrong_only、keyword、limit、offset"},
		{"questions", "post", "录入通用题目；参考答案必须显式确认才能自动判分"},
		{"questions/{id}", "get", "获取题目"}, {"questions/{id}", "put", "按 revision 更新题目"}, {"questions/{id}/history", "get", "历次作答与有效批改"},
		{"papers", "get", "列出试卷"}, {"papers", "post", "按筛选、指定题号或选题方式（sequential/random/chapter/wrong/due/weak/recent/mastery/manual）创建不可变试卷"}, {"papers/{id}", "get", "获取不含答案的试卷"},
		{"attempts", "get", "列出作答"}, {"attempts", "post", "用 paper_id 与 client_id 幂等创建作答"}, {"attempts/{id}", "get", "获取作答、批改历史与冲突"},
		{"attempts/{id}", "put", "按 revision 保存答案；版本不匹配时保存冲突副本，返回 conflicts；resolve_conflict_id 用于选择版本"},
		{"attempts/{id}", "delete", "删除练习记录；清理批改、冲突与批改任务，并重算受影响题目的掌握度与复习计划"},
		{"attempts/{id}/submit", "post", "交卷；练习模式可以用 question_id 单题提交；重复提交幂等"},
		{"attempts/{id}/regrade", "post", "重新批改已提交的 question_id"}, {"attempts/{id}/grades/{questionID}", "put", "人工修正批改并重算学习统计与复习计划"},
		{"documents", "get", "列出导入资料"}, {"documents", "post", "保存原文件及页面，创建逐页识别任务；页面 role 为 question 或 answer"},
		{"jobs", "get", "查询导入及批改任务；pending/running/done/failed"}, {"jobs/{id}/retry", "post", "重试本人失败任务"}, {"report", "get", "正式批改统计；待复核结果不进入错误率"}, {"files/{id}", "get", "获取本人文件的鉴权 URL"},
	}
	for _, endpoint := range endpoints {
		path := "/api/v1/study/" + endpoint.path
		item, ok := paths[path].(map[string]any)
		if !ok {
			item = map[string]any{}
			paths[path] = item
		}
		parameters := []map[string]any{}
		if endpoint.path != "" {
			for _, key := range []string{"id", "questionID"} {
				if strings.Contains(endpoint.path, "{"+key+"}") {
					parameters = append(parameters, map[string]any{"name": key, "in": "path", "required": true, "schema": map[string]any{"type": "integer"}})
				}
			}
		}
		op := map[string]any{"tags": []string{"Study"}, "summary": endpoint.summary, "responses": map[string]any{"200": map[string]any{"description": "JSON envelope {code,message,data}"}}, "parameters": parameters}
		if endpoint.method == "post" || endpoint.method == "put" {
			op["requestBody"] = map[string]any{"required": true, "content": map[string]any{"application/json": map[string]any{"schema": map[string]any{"type": "object"}}}}
		}
		item[endpoint.method] = op
	}
	paths["/api/v1/files/documents"] = map[string]any{"post": map[string]any{"tags": []string{"File"}, "summary": "上传 PDF 或图片资料（最大 100 MiB 请求体）", "requestBody": map[string]any{"required": true, "content": map[string]any{"multipart/form-data": map[string]any{"schema": map[string]any{"type": "object", "properties": map[string]any{"file": map[string]any{"type": "string", "format": "binary"}}, "required": []string{"file"}}}}}, "responses": map[string]any{"200": map[string]any{"description": "返回 image_id、image_url、mime_type"}}}}
}
