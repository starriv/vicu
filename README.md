# Vicu

![Platform](https://img.shields.io/badge/platform-iOS%2018%2B-blue)
![Swift](https://img.shields.io/badge/Swift-6.0-orange)
![UI](https://img.shields.io/badge/SwiftUI-Liquid%20Glass-7d4bff)

A radically simple, private, full-featured, AI-native iOS client for your brokerage account, supporting Alpaca and Long Bridge.

投资，化繁为简。极致简洁、安全隐私、功能齐全的 AI 原生券商账户 iOS 客户端，支持 Alpaca 与长桥证券。

> Vicu is named after the vicuña, a close relative of the alpaca.
>
> Vicu 取意于 vicuña，一种与 alpaca 亲缘相近的南美驼科动物。

[English](#english) | [简体中文](#简体中文)

---

## English

<p>
  <img src="assets/appstore/marketing/en/iphone-6.9/01.png" width="19%" alt="Investing, without the noise: choosing Alpaca or Long Bridge on the sign-in screen">
  <img src="assets/appstore/marketing/en/iphone-6.9/02.png" width="19%" alt="Your portfolio, at a glance: the portfolio home screen">
  <img src="assets/appstore/marketing/en/iphone-6.9/03.png" width="19%" alt="See where your money sits: the holdings ring on the home screen">
  <img src="assets/appstore/marketing/en/iphone-6.9/04.png" width="19%" alt="The whole market on one screen: the Markets tab">
  <img src="assets/appstore/marketing/en/iphone-6.9/05.png" width="19%" alt="Live quotes, one tap from an order: the asset detail screen">
</p>
<p>
  <img src="assets/appstore/marketing/en/iphone-6.9/06.png" width="19%" alt="A clean ticket for every order: the order entry screen">
  <img src="assets/appstore/marketing/en/iphone-6.9/07.png" width="19%" alt="Option strategies, made clear: grouped option positions and a strategy's payoff at expiration">
  <img src="assets/appstore/marketing/en/iphone-6.9/08.png" width="19%" alt="Follow themes, not just tickers: investment themes on the Markets tab">
  <img src="assets/appstore/marketing/en/iphone-6.9/09.png" width="19%" alt="AI briefs, built on the numbers: the Market Pulse screen and a per-stock AI insight">
  <img src="assets/appstore/marketing/en/iphone-6.9/10.png" width="19%" alt="No ads, no tracking: Vicu's privacy commitments">
</p>

Vicu is a native iOS client for your existing brokerage account at Alpaca or Long Bridge, built on four principles: simplicity, privacy, complete functionality and AI at its core.

### Simple. Clear and focused.

Vicu contains no advertising, no promotional prompts and no content feed. The interface is built entirely in SwiftUI and follows the system design language, including Liquid Glass on iOS 26 and light and dark appearance.

### Private. No ads, no tracking.

Vicu does not integrate advertising SDKs, third-party analytics or trackers.

You sign in on your broker's own authorization page; Vicu never receives your brokerage password and no API key is required. Vicu does not sell personal information. The client source code is public in this repository.

[Read the privacy policy](https://vicu.trading/privacy/)

### Full-featured. From account to order.

- **Account.** Portfolio value and performance, buying power, positions and profit or loss.
- **Markets.** Trading session, major indices, Market Temperature and investment themes on one screen.
- **Quotes.** Charts across time ranges, with bid, ask and spread for each stock.
- **Stock trading.** Market and limit orders, sized by shares or by dollar amount, with optional extended hours and margin.
- **Options.** Option chains organized by expiration date, with order entry for each contract.
- **Orders.** Full order history with live status, plus Live Activities on the Lock Screen and in the Dynamic Island.

### AI-native. Market updates, company briefs, industry digests.

Vicu's AI produces concise briefs at three levels: the market, the company and the industry.

- **Market updates.** Market Pulse summarizes the session: index performance, fund flows and leading themes, one line each.
- **Company briefs.** Each stock has an AI insight covering its drivers, valuation and key price levels.
- **Industry digests.** Each investment theme has an AI Theme Brief covering its leaders, its laggards and the news behind the move.

Every statement is grounded in data shown on the same screen. Where no news explains a move, Vicu says so. AI content describes the market and is not investment advice.

### Requirements

- iOS 18 or later. Liquid Glass requires iOS 26.
- Interface languages: English and Simplified Chinese.
- Your own brokerage account at Alpaca (paper or live) or Long Bridge (live).

### Affiliation

The Vicu client in this repository is open source. Vicu Server is a separate, proprietary service operated by the Vicu team and is not part of this repository.

Vicu Server is the value-added service provider for the Vicu app. It currently delivers the AI features described above and will deliver further value-added services over time, all intended to enhance the app experience.

When you sign in with a brokerage account, authorization is granted to Vicu Server, which holds the resulting OAuth credentials in encrypted form and relays account and trading requests to your broker on your behalf.

### Supported brokers

| Broker | Accounts | Trading |
| --- | --- | --- |
| Alpaca | Paper and live | US stocks, ETFs and options |
| Long Bridge | Live | US stocks, ETFs and options; holdings and orders in other markets are shown for reference only |

### Disclaimer

Screenshots use an Alpaca paper trading account. Vicu is an independent third-party client, not affiliated with or endorsed by Alpaca, Long Bridge or any other brokerage. It does not open brokerage accounts, hold customer funds or provide investment advice; brokerage services are provided by your broker. AI content is informational only. Trading involves risk, including loss of principal.

---

## 简体中文

<p>
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/01.png" width="19%" alt="投资，化繁为简：登录页选择 Alpaca 或长桥证券">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/02.png" width="19%" alt="你的组合，一目了然：投资组合首页">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/03.png" width="19%" alt="每笔持仓，占比清楚：首页持仓分布圆环">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/04.png" width="19%" alt="市场全貌，一屏看清：市场页">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/05.png" width="19%" alt="看准行情，随手下单：个股详情页">
</p>
<p>
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/06.png" width="19%" alt="下单，干净利落：下单页">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/07.png" width="19%" alt="期权组合，结构清晰：期权组合持仓与到期盈亏曲线">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/08.png" width="19%" alt="跟踪主题，不只是个股：市场页的投资主题">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/09.png" width="19%" alt="AI 简报与速览，用数据说话：市场脉搏页与个股 AI 速览">
  <img src="assets/appstore/marketing/zh-Hans/iphone-6.9/10.png" width="19%" alt="无广告，无追踪：Vicu 的隐私承诺">
</p>

Vicu 是一款原生 iOS 客户端，用于管理你在 Alpaca 或长桥证券已开立的证券账户。它围绕四点构建：极致简洁、安全隐私、功能齐全、AI 原生。

### 极致简洁。清晰，专注。

Vicu 不含广告、推销提示或信息流。界面完全使用 SwiftUI 构建，遵循系统设计语言，支持 iOS 26 的 Liquid Glass 以及浅色与深色外观。

### 安全隐私。无广告，无追踪。

Vicu 不接入广告 SDK、第三方统计或追踪工具。

在券商官方授权页面登录即可完成连接，Vicu 不会获取你的券商登录密码，也无需提供 API 密钥。Vicu 不出售个人信息。客户端源代码在本仓库公开。

[阅读隐私政策](https://vicu.trading/privacy/)

### 功能齐全。从账户到下单。

- **账户。** 投资组合市值与收益、购买力、持仓与盈亏。
- **市场。** 交易时段、主要指数、「市场温度」与「投资主题」，同在一屏。
- **行情。** 多个时间范围的图表，以及每只股票的买价、卖价与价差。
- **股票交易。** 支持市价单与限价单，可按股数或按金额下单，可选盘前盘后与融资。
- **期权。** 期权链按到期日排列，可对每份合约下单。
- **订单。** 完整的订单记录与实时状态，并通过实时活动显示在锁屏和灵动岛。

### AI 原生。市场动态、公司简报、行业摘要。

Vicu 的 AI 从市场、公司、行业三个层面生成简报，帮助你快速掌握要点。

- **市场动态。**「市场脉搏」概括当日行情：指数表现、资金流向与领涨主线，各以一句话呈现。
- **公司简报。** 每只股票均提供「AI 速览」，涵盖驱动因素、估值水平与关键价位。
- **行业摘要。** 每个投资主题均配有「AI 主题速览」，梳理领涨与领跌标的，并结合新闻说明涨跌原因。

所有结论均以同屏可见的数据为依据。缺乏新闻依据时，Vicu 会明确说明。AI 内容仅描述市场，不构成投资建议。

### 使用要求

- iOS 18 或更高版本。Liquid Glass 需要 iOS 26。
- 界面语言：英文和简体中文。
- 你本人的券商账户：Alpaca 模拟账户或真实账户，或长桥证券真实账户。

### 关联关系

本仓库中的 Vicu 客户端为开源软件。Vicu Server 是由 Vicu 团队运营的独立闭源服务，不包含在本仓库中。

Vicu Server 是 Vicu App 的增值服务提供方，目前提供上文所述的 AI 功能，未来将陆续提供更多增值服务，用于增强 App 的使用体验。

使用券商账户登录时，授权授予 Vicu Server，由其加密保管相应的 OAuth 凭据，并代你向券商转发账户与交易请求。

### 支持券商

| 券商 | 账户类型 | 交易范围 |
| --- | --- | --- |
| Alpaca | 模拟账户与真实账户 | 美股、ETF 与期权 |
| 长桥证券 | 真实账户 | 美股、ETF 与期权；其他市场的持仓与订单仅供查看 |

### 免责声明

截图来自 Alpaca 模拟账户。Vicu 是独立第三方客户端，与 Alpaca、长桥证券及其他任何券商均无隶属或背书关系。Vicu 不开立证券账户，不持有客户资金，不提供投资建议；证券经纪服务由你的券商提供。AI 内容仅供参考。交易有风险，可能损失本金。
