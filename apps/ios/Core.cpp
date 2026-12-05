// =====================================================================
//  BYTE FORCE - Core.cpp (C++17): the tracker ENGINE shared by the phone apps
//
//  What it is for:
//    The same tracker rules as src/main.cpp (expenses, categories, budgets,
//    monthly report, XP), but instead of a keyboard menu it answers requests
//    from the iPhone and Android apps.
//
//  How it works:
//    - BFInitialize(path): loads the data file when the app starts.
//    - BFRequest(operation, payload): "state" returns all data as JSON text,
//      "update" changes the data (add expense, budget, ...).
//    - Returns char* (C text) because Objective-C++ and Java can only call
//      plain C functions. try/catch turns any error into an error message
//      instead of a crash.
//
//  AI assistance: parts of this file were written with the help of an AI assistant
//  (Claude, by Anthropic). Our team reviewed it and can explain it.
// =====================================================================

#include <iostream>
#include <fstream>
#include <sstream>
#include <iomanip>
#include <string>
#include <vector>
#include <map>
#include <set>
#include <cmath>
#include <ctime>
#include <climits>
#include <cstdio>
using namespace std;

// Byte Force: a C++17 console project. Money is stored as whole UZS.
struct Expense { long long amount; int category; string date, note; };
vector<Expense> expenses;
map<string,long long> budgets;
set<string> rewards;
struct CustomCategory { string name, emoji; };
vector<CustomCategory> customCategories;
int categoryCount(){return 6+(int)customCategories.size();}
int lang=0;
string DATA="byte_force_data.txt";
string t(string en,string ru,string uz){return lang==0?en:lang==1?ru:uz;}
string category(int n){
 if(n>=6)return customCategories.at(n-6).name;
 const string names[3][6]={
 {"Food","Transport","Education","Sport","Entertainment","Other"},
 {"Еда","Транспорт","Образование","Спорт","Развлечения","Другое"},
 {"Oziq-ovqat","Transport","Ta’lim","Sport","Ko‘ngilochar","Boshqa"}};
 return names[lang][n];
}
string input(string prompt){cout<<prompt;string s;if(!getline(cin,s)){cout<<"\n";exit(0);}return s;}
long long number(string prompt,long long lo,long long hi){
 while(true){string s=input(prompt);istringstream in(s);long long n;char extra;
 if((in>>n)&&!(in>>extra)&&n>=lo&&n<=hi)return n;
 cout<<t("Enter a valid whole number.\n","Введите корректное целое число.\n","To‘g‘ri butun son kiriting.\n");}
}
bool digits(string s){for(char c:s)if(c<'0'||c>'9')return false;return !s.empty();}
bool monthOK(string s){return s.size()==7&&s[4]=='-'&&digits(s.substr(0,4))&&digits(s.substr(5,2))&&stoi(s.substr(0,4))>=1900&&stoi(s.substr(5,2))>=1&&stoi(s.substr(5,2))<=12;}
bool dateOK(string s){
 if(s.size()!=10||!monthOK(s.substr(0,7))||s[7]!='-'||!digits(s.substr(8)))return false;
 int y=stoi(s.substr(0,4)),m=stoi(s.substr(5,2)),d=stoi(s.substr(8));
 int days[]={31,28,31,30,31,30,31,31,30,31,30,31};
 if(y%400==0||(y%4==0&&y%100!=0))days[1]=29;
 return d>=1&&d<=days[m-1];
}
string today(){time_t now=time(nullptr);tm local=*localtime(&now);char b[11];strftime(b,sizeof(b),"%Y-%m-%d",&local);return b;}
string askMonth(){while(true){string m=input(t("Month (YYYY-MM): ","Месяц (ГГГГ-ММ): ","Oy (YYYY-MM): "));if(monthOK(m))return m;cout<<t("Invalid month.\n","Неверный месяц.\n","Oy noto‘g‘ri.\n");}}
long long total(string month){long long sum=0;for(const auto&e:expenses)if(e.date.substr(0,7)==month)sum+=e.amount;return sum;}
bool save(){
 ofstream f(DATA+".tmp");if(!f)return false;
 f<<"BYTEFORCE1\n";
 for(const auto&c:customCategories)f<<"C "<<quoted(c.name)<<' '<<quoted(c.emoji)<<'\n';
 for(const auto&b:budgets)f<<"B "<<b.first<<' '<<b.second<<'\n';
 for(const auto&r:rewards)f<<"R "<<r<<'\n';
 for(const auto&e:expenses)f<<"E "<<e.amount<<' '<<e.category<<' '<<e.date<<' '<<quoted(e.note)<<'\n';
 f.close();if(!f)return false;
 return rename((DATA+".tmp").c_str(),DATA.c_str())==0;
}
void persist(){if(!save())cout<<t("WARNING: Could not save. Keep this program open and check folder permissions.\n","ВНИМАНИЕ: Не удалось сохранить. Проверьте права на папку.\n","DIQQAT: Saqlanmadi. Papka ruxsatlarini tekshiring.\n");}
bool load(){
 ifstream f(DATA);if(!f){ifstream probe(DATA);return true;}
 string line;if(!getline(f,line)||line!="BYTEFORCE1")return false;
 while(getline(f,line)){
 istringstream in(line);char kind;in>>kind;
 if(kind=='C'){CustomCategory c;if(!(in>>quoted(c.name)>>quoted(c.emoji))||c.name.empty()||c.name.size()>120||c.emoji.empty()||c.emoji.size()>40||customCategories.size()>=30)return false;customCategories.push_back(c);}
 else if(kind=='B'){string m;long long b;if(!(in>>m>>b)||!monthOK(m)||b<=0||b>1000000000000LL)return false;budgets[m]=b;}
 else if(kind=='R'){string m;if(!(in>>m)||!monthOK(m))return false;rewards.insert(m);}
 else if(kind=='E'){Expense e;if(!(in>>e.amount>>e.category>>e.date>>quoted(e.note))||e.amount<=0||e.amount>1000000000LL||e.category<0||e.category>=categoryCount()||!dateOK(e.date)||expenses.size()>=10000)return false;expenses.push_back(e);}
 else return false;
 }return true;
}
void chooseLanguage(){cout<<"\n1. 🇬🇧 English\n2. 🇷🇺 Русский\n3. 🇺🇿 O‘zbekcha\n";lang=(int)number("Choose / Выберите / Tanlang (1-3): ",1,3)-1;}
void show(const Expense&e,int i){cout<<i<<" | "<<e.date<<" | "<<e.amount<<" UZS | "<<category(e.category)<<" | "<<e.note<<'\n';}
void list(){if(expenses.empty())cout<<t("No expenses yet.\n","Расходов пока нет.\n","Hali xarajat yo‘q.\n");for(size_t i=0;i<expenses.size();++i)show(expenses[i],(int)i+1);}
void report(string m){
 long long sum=total(m);cout<<"\n--- "<<m<<" ---\n"<<t("Total: ","Всего: ","Jami: ")<<sum<<" UZS\n";
 vector<long long> cats(categoryCount(),0);for(const auto&e:expenses)if(e.date.substr(0,7)==m)cats[e.category]+=e.amount;
 int top=0;for(int i=0;i<categoryCount();i++){if(cats[i]>cats[top])top=i;cout<<category(i)<<": "<<cats[i]<<" UZS";if(sum)cout<<" ("<<fixed<<setprecision(1)<<(100.0*cats[i]/sum)<<"%)";cout<<'\n';}
 if(budgets.count(m)){
 long long b=budgets[m];cout<<t("Budget: ","Бюджет: ","Budjet: ")<<b<<" UZS\n";
 cout<<t("Remaining: ","Осталось: ","Qoldiq: ")<<b-sum<<" UZS\n";
 if(sum>b)cout<<t("WARNING: Monthly budget exceeded!\n","ВНИМАНИЕ: Месячный бюджет превышен!\n","DIQQAT: Oylik budjetdan oshdingiz!\n");
 else if(sum>=b*0.8)cout<<t("Careful: at least 80% of your budget is used.\n","Осторожно: использовано не менее 80% бюджета.\n","Ehtiyot bo‘ling: budjetning kamida 80% sarflandi.\n");
 if(cats[0]>b*0.4)cout<<t("Tip: food exceeds 40% of your budget. Plan meals before spending.\n","Совет: еда превышает 40% бюджета. Планируйте питание.\n","Maslahat: ovqatga budjetning 40% dan ko‘pi ketdi. Oldindan reja qiling.\n");
 }else cout<<t("Set a monthly budget to enable budget warnings.\n","Задайте месячный бюджет для предупреждений.\n","Ogohlantirishlar uchun oylik budjet belgilang.\n");
 if(sum)cout<<t("Largest category: ","Главная категория: ","Eng katta toifa: ")<<category(top)<<'\n';
}
void add(){
 if(expenses.size()>=10000){cout<<t("Record limit reached.\n","Достигнут лимит записей.\n","Yozuvlar chegarasiga yetildi.\n");return;}
 Expense e;e.amount=number(t("Amount (whole UZS): ","Сумма (целые UZS): ","Miqdor (butun so‘m): "),1,1000000000LL);
 for(int i=0;i<categoryCount();i++)cout<<i+1<<". "<<category(i)<<'\n';
 e.category=(int)number(t("Category: ","Категория: ","Toifa: "),1,categoryCount())-1;
 while(true){e.date=input(t("Date YYYY-MM-DD (Enter = today): ","Дата ГГГГ-ММ-ДД (Enter = сегодня): ","Sana YYYY-MM-DD (Enter = bugun): "));if(e.date.empty())e.date=today();if(dateOK(e.date)&&e.date<=today())break;cout<<t("Invalid date or future date.\n","Неверная или будущая дата.\n","Sana noto‘g‘ri yoki kelajakda.\n");}
 if(rewards.count(e.date.substr(0,7))){cout<<t("This month is closed. No new expenses can be added.\n","Этот месяц закрыт. Новые расходы добавить нельзя.\n","Bu oy yopilgan. Yangi xarajat qo‘shib bo‘lmaydi.\n");return;}
 e.note=input(t("Note (optional): ","Заметка (необязательно): ","Izoh (ixtiyoriy): "));
 expenses.push_back(e);persist();cout<<t("Expense added.\n","Расход добавлен.\n","Xarajat qo‘shildi.\n");report(e.date.substr(0,7));
}
void search(){string q=input(t("Search date, category, amount or note: ","Поиск: дата, категория, сумма или заметка: ","Sana, toifa, miqdor yoki izohni qidiring: "));int found=0;for(size_t i=0;i<expenses.size();i++){const auto&e=expenses[i];string s=e.date+" "+category(e.category)+" "+to_string(e.amount)+" "+e.note;if(s.find(q)!=string::npos){show(e,(int)i+1);found++;}}cout<<t("Matches: ","Совпадений: ","Topildi: ")<<found<<'\n';}
void budget(){string m=askMonth();if(rewards.count(m)){cout<<t("This month is closed.\n","Этот месяц закрыт.\n","Bu oy yopilgan.\n");return;}budgets[m]=number(t("Monthly budget (UZS): ","Месячный бюджет (UZS): ","Oylik budjet (so‘m): "),1,1000000000000LL);persist();report(m);}
void progress(){
 int xp=(int)rewards.size()*100;cout<<"\nXP: "<<xp<<" | "<<t("Level: ","Уровень: ","Daraja: ")<<1+xp/300<<'\n';
 cout<<t("Earn 100 XP by closing a past month with recorded expenses below budget. Once closed, it cannot be changed.\n","Получите 100 XP: закройте прошлый месяц с расходами ниже бюджета. После закрытия он недоступен для изменений.\n","O‘tgan oyni xarajatlar budjetdan kam bo‘lsa yoping va 100 XP oling. Yopilgan oy o‘zgartirilmaydi.\n");
 string m=askMonth();bool has=false;for(const auto&e:expenses)if(e.date.substr(0,7)==m)has=true;
 if(m>=today().substr(0,7)||!has||!budgets.count(m)||total(m)>=budgets[m]||rewards.count(m)){cout<<t("Not eligible: month must be past, have expenses, be below budget and not already rewarded.\n","Нельзя: месяц должен быть прошлым, содержать расходы ниже бюджета и ещё не иметь награды.\n","Mos emas: oy o‘tgan, xarajatli, budjetdan kam va hali mukofotlanmagan bo‘lishi kerak.\n");return;}
 cout<<t("Close this month permanently?\n","Закрыть этот месяц окончательно?\n","Bu oyni butunlay yopasizmi?\n");
 if(number(t("1 = Yes, 0 = Cancel: ","1 = Да, 0 = Отмена: ","1 = Ha, 0 = Bekor qilish: "),0,1)==1){rewards.insert(m);persist();cout<<t("Well done! +100 XP.\n","Отлично! +100 XP.\n","Barakalla! +100 XP.\n");}
}
int terminal_main(){
 chooseLanguage();if(!load()){cerr<<t("Data file is invalid. To protect it, the program will exit without saving.\n","Файл повреждён. Программа завершится без сохранения.\n","Fayl noto‘g‘ri. Uni himoya qilish uchun dastur saqlamasdan yopiladi.\n");return 1;}
 while(true){
 cout<<"\n====================================\n BYTE FORCE | PERSONAL EXPENSE TRACKER\n====================================\n";
 cout<<"1. "<<t("Add expense","Добавить расход","Xarajat qo‘shish")<<"\n2. "<<t("Show expenses","Показать расходы","Xarajatlarni ko‘rish")<<"\n3. "<<t("Search","Поиск","Qidirish")<<"\n4. "<<t("Monthly report and habits","Месячный отчёт и привычки","Oylik hisobot va odatlar")<<"\n5. "<<t("Set monthly budget","Установить месячный бюджет","Oylik budjet belgilash")<<"\n6. "<<t("Savings rewards","Награды за экономию","Tejash mukofotlari")<<"\n7. "<<t("Change language","Сменить язык","Tilni almashtirish")<<"\n0. "<<t("Save and exit","Сохранить и выйти","Saqlash va chiqish")<<'\n';
 int choice=(int)number("> ",0,7);
 switch(choice){case 1:add();break;case 2:list();break;case 3:search();break;case 4:report(askMonth());break;case 5:budget();break;case 6:progress();break;case 7:chooseLanguage();break;case 0:if(save())return 0;cout<<t("Save failed. Try again.\n","Не удалось сохранить. Повторите.\n","Saqlanmadi. Qayta urinib ko‘ring.\n");}
 }
}

string escapeJSON(string s){string r="\"";for(unsigned char c:s){if(c=='"'||c=='\\'){r+='\\';r+=c;}else if(c<32){char b[7];snprintf(b,7,"\\u%04x",c);r+=b;}else r+=c;}return r+'"';}
string state(){ostringstream o;o<<"{\"today\":"<<escapeJSON(today())<<",\"xp\":"<<rewards.size()*100<<",\"expenses\":[";bool first=true;for(auto&e:expenses){if(!first)o<<',';first=false;o<<"{\"amount\":"<<e.amount<<",\"category\":"<<e.category<<",\"date\":"<<escapeJSON(e.date)<<",\"note\":"<<escapeJSON(e.note)<<'}';}o<<"],\"budgets\":{";first=true;for(auto&b:budgets){if(!first)o<<',';first=false;o<<escapeJSON(b.first)<<':'<<b.second;}o<<"},\"closed\":[";first=true;for(auto&r:rewards){if(!first)o<<',';first=false;o<<escapeJSON(r);}o<<"],\"customCategories\":[";first=true;for(auto&c:customCategories){if(!first)o<<',';first=false;o<<"{\"name\":"<<escapeJSON(c.name)<<",\"emoji\":"<<escapeJSON(c.emoji)<<'}';}o<<"]}";return o.str();}
string decode(string s){string r;for(size_t i=0;i<s.size();i++){if(s[i]=='+')r+=' ';else if(s[i]=='%'&&i+2<s.size()){string h=s.substr(i+1,2);if(h.find_first_not_of("0123456789abcdefABCDEF")!=string::npos)throw runtime_error("Invalid encoding");r+=(char)stoi(h,nullptr,16);i+=2;}else r+=s[i];}return r;}
map<string,string> form(string s){map<string,string> r;istringstream in(s);string p;while(getline(in,p,'&')){auto i=p.find('=');if(i!=string::npos)r[decode(p.substr(0,i))]=decode(p.substr(i+1));}return r;}
long long integer(string s,long long max){if(!digits(s)||s.size()>13)throw runtime_error("Invalid amount");long long n=stoll(s);if(n<1||n>max)throw runtime_error("Amount out of range");return n;}
void change(map<string,string> p){auto oldC=customCategories;auto oldE=expenses;auto oldB=budgets;auto oldR=rewards;try{string action=p["action"],m=p["month"];
 if(action=="expense"){Expense e;e.amount=integer(p["amount"],1000000000LL);e.category=(int)integer(p["category"],categoryCount())-1;e.date=p["date"];e.note=p["note"];if(!dateOK(e.date)||e.date>today()||e.note.size()>500||expenses.size()>=10000)throw runtime_error("Invalid expense");if(rewards.count(e.date.substr(0,7)))throw runtime_error("Month is closed");expenses.push_back(e);}
 else if(action=="category"){string name=p["name"],emoji=p["emoji"];auto a=name.find_first_not_of(" \t\r\n");if(a==string::npos)throw runtime_error("Category name required");name=name.substr(a,name.find_last_not_of(" \t\r\n")-a+1);if(name.size()>120||emoji.empty()||emoji.size()>40||customCategories.size()>=30)throw runtime_error("Invalid category or category limit reached");for(unsigned char c:name)if(c<32)throw runtime_error("Invalid category name");for(auto&c:customCategories)if(c.name==name)throw runtime_error("Category already exists");customCategories.push_back({name,emoji});}
 else if(action=="delete_category"){int index=(int)integer(p["category"],categoryCount())-1;if(index<6)throw runtime_error("Default categories cannot be deleted");const auto&c=customCategories.at(index-6);if(c.name!=p["name"]||c.emoji!=p["emoji"])throw runtime_error("Category changed. Refresh and try again");for(auto&e:expenses){if(e.category==index)e.category=5;else if(e.category>index)e.category--;}customCategories.erase(customCategories.begin()+index-6);}
 else if(action=="budget"){if(!monthOK(m)||rewards.count(m))throw runtime_error("Invalid or closed month");budgets[m]=integer(p["amount"],1000000000000LL);}
 else if(action=="reward"){bool has=false;for(auto&e:expenses)if(e.date.substr(0,7)==m)has=true;if(!monthOK(m)||m>=today().substr(0,7)||!has||!budgets.count(m)||total(m)>=budgets[m]||rewards.count(m))throw runtime_error("Month is not eligible for a reward");rewards.insert(m);}
 else throw runtime_error("Unknown action");if(!save())throw runtime_error("Could not save data");
 }catch(...){customCategories=oldC;expenses=oldE;budgets=oldB;rewards=oldR;throw;}}


#include <cstdlib>
#include <cstring>
#include <filesystem>
static bool engineReady=false;
extern "C" char* BFInitialize(const char* path){
 try {
 DATA=path;expenses.clear();budgets.clear();rewards.clear();customCategories.clear();engineReady=false;
 if(std::filesystem::exists(DATA)){ifstream probe(DATA);if(!probe.good())throw runtime_error("Saved data cannot be read. No changes were made.");}
 if(!load())throw runtime_error("Saved data is invalid. No changes were made. Restore a backup before continuing.");
 engineReady=true;return strdup(state().c_str());
 }catch(const exception&e){return strdup(("{\"error\":"+escapeJSON(e.what())+"}").c_str());}
}
extern "C" char* BFRequest(const char* operation,const char* payload){
 try{
 if(!engineReady)throw runtime_error("Saved data could not be loaded. No changes are allowed.");
 string op=operation;if(op=="update")change(form(payload));else if(op!="state")throw runtime_error("Unknown request");
 return strdup(state().c_str());
 }catch(const exception&e){return strdup(("{\"error\":"+escapeJSON(e.what())+"}").c_str());}
}
extern "C" void BFFree(char* p){free(p);}
