# 插件版本发布

现有插件以根目录的 `Packages` 为准
每个插件只列一个正式版本
历史版本的安装包和归档页可以继续保留
单独上传一个测试包不会把它变成正式版

更新时把新包和打包工具生成的 `Packages`　`Packages.gz`　`Packages.bz2`　`Release` 一起提交
无需手工改首页的版本号和下载链接
新插件仍需要先添加三语卡片和说明页 并在个人网站添加对应的介绍

## 自动发布

合并到 main 后在 GitHub Actions 查看 Publish and verify plugin catalog

- check 会核对压缩索引 文件名 包内标识 版本 架构 大小 校验值 说明页和图标
- publish 只会发布通过检查的静态页面和软件包
- verify 在正式域名重新下载插件 比较两个网站的版本和链接 每天也会独立巡检
- 发布前失败会保留原站 发布后失败会报告异常 不会自动撤回已上线版本

版本清单文件 `plugin-versions.json` 与页面同一批发布
个人网站只接收已审核的插件标识和版本 不从清单读取跳转地址
若浏览器提示暂时显示上次保存的版本 可检查清单是否可访问
修复后可在 Actions 中从 main 手动运行同一流程

## 本地检查

在仓库根目录执行下面的命令
输出路径需要是尚未创建的目录
运行浏览器检查时可用 CHROME_PATH 指定 Chrome 可执行文件

```sh
python3 tools/test_catalog.py
work=$(mktemp -d)
python3 tools/catalog.py "$work/site"
npm install --prefix "$work" --ignore-scripts --no-save playwright-core@1.66.1
NODE_PATH="$work/node_modules" node tools/catalog-browser.cjs "$work/site"
```

首页和说明页是发布模板
页面中的当前版本下载按钮用 `data-current-deb` 标识
请勿给历史归档链接加上这个属性
