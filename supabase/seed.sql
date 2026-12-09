-- Starter data. Safe to run more than once.
insert into public.communities (id, name, description, type, tags) values
 ('etf','IndexInvestors','Passive investing, ETFs and portfolio construction. Show your reasoning.','public','{Funds}'),
 ('val','ValueEvidence','Valuation theses with sources. Challenge the assumptions behind every multiple.','public','{Stocks}'),
 ('macro','MacroReading','Rates, inflation and central banks. Cite the data release.','public','{Macro}'),
 ('crypto','CryptoCritics','Crypto claims examined for evidence, not hype.','public','{Crypto}'),
 ('club','Vilnius Youth Invest Club','Weekly sessions for a school investing club. Facilitator-led. Members only.','private','{Clubs}'),
 ('esg','Green Thesis Lab','Invite-only research circle on energy transition names.','private','{Stocks}'),
 ('beg','BeginnerBasics','Plain-language questions about investing. No question is too basic.','public','{Funds}'),
 ('div','DividendDesk','Dividend theses with payout history, cash flow and risks.','public','{Stocks}'),
 ('rates','BondsAndRates','Bonds, yields and the rate cycle, explained with data.','public','{Macro}')
on conflict (id) do nothing;

insert into public.gift_catalog (id, name, price_coins, sort) values
 (0,'Clear explanations',20,0),(1,'Great examples',30,1),(2,'Beginner friendly',30,2),(3,'Well sourced',50,3)
on conflict (id) do nothing;

insert into public.challenges (id, title, summary, xp, minutes, icon, sort) values
 ('missing-evidence','Spot the missing evidence','Read a thesis and name what source would test it.',20,3,'target',0),
 ('survivorship','Survivorship bias, in practice','Find the bias in 3 short fund performance claims.',30,5,'shield',1),
 ('hype-check','Hype or confirmed? Check the news','Trace 3 headlines back to their primary source.',30,5,'mega',2),
 ('read-filing','Read a filing: the 3 numbers that matter','Guided lesson using a public annual report.',40,8,'book',3),
 ('other-side','Argue the other side','Write the best counterargument to a post you agree with.',50,10,'msg',4)
on conflict (id) do nothing;
