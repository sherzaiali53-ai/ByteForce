// =====================================================================
//  BYTE FORCE - Personal Expense Tracker (C++17 console program)
//  Team: Muhammad Ali M. Doud, Islom Yoldoshev, Muhammad Islamov
//  Money is stored as whole UZS (so'm), so we use whole numbers only.
//
//  AI assistance: parts of this code were written with the help of an
//  AI assistant (Claude, by Anthropic). Every team member reviewed it
//  and can explain it. This is also stated in our report and README.
// =====================================================================

#include <iostream>   // cout, cin: print to the screen and read the keyboard
#include <fstream>    // ifstream, ofstream: read and write the data file
#include <sstream>    // istringstream: turn text into a number safely
#include <iomanip>    // setprecision, quoted: format numbers and notes
#include <string>     // string: text (dates, notes, months)
#include <vector>     // vector: a list that can grow (all expenses)
#include <map>        // map: month -> budget
#include <set>        // set: months that already got XP (no duplicates)
#include <cmath>
#include <ctime>      // time, localtime: today's date
#include <climits>
#include <cstdio>     // rename: replace the old file with the new one
using namespace std;


// =====================================================================
//  1. DATA: how we keep the information in memory
// =====================================================================

// One expense = 4 values kept together in one struct.
struct Expense {
    long long amount;   // long long because UZS amounts can be very big
    int category;       // 0 = Food, 1 = Transport, ... (number of the category)
    string date;        // "YYYY-MM-DD"
    string note;        // optional text, e.g. "Lunch"
};

// A category the user makes, with an emoji (for example "Coffee", "☕").
struct CustomCategory {
    string name, emoji;
};

vector<Expense> expenses;                 // all expenses (grows with push_back)
map<string, long long> budgets;           // "2026-11" -> 500000
set<string> rewards;                      // months that already gave +100 XP
vector<CustomCategory> customCategories;  // the user's own categories

int lang = 0;                             // 0 = English, 1 = Russian, 2 = Dari
const string DATA = "byte_force_data.txt";  // the file where we save everything

// 6 built-in categories + the user's own ones.
int categoryCount() {
    return 6 + (int)customCategories.size();
}


// =====================================================================
//  2. LANGUAGES: one function picks the right text
// =====================================================================

// t() gets the same text in 3 languages and returns the one the user chose.
string t(string en, string ru, string fa) {
    return lang == 0 ? en : lang == 1 ? ru : fa;
}

// Returns the name of category number n in the chosen language.
string category(int n) {
    if (n >= 6) return customCategories.at(n - 6).name;   // a custom category
    const string names[3][6] = {                           // 2D array: [language][category]
        {"Food", "Transport", "Education", "Sport", "Entertainment", "Other"},
        {"Еда", "Транспорт", "Образование", "Спорт", "Развлечения", "Другое"},
        {"خوراک", "ترانسپورت", "تحصیل", "ورزش", "سرگرمی", "دیگر"}};
    return names[lang][n];
}


// =====================================================================
//  3. INPUT AND CHECKS: wrong input can never crash the program
// =====================================================================

// Shows a question and reads one full line from the keyboard.
string input(string prompt) {
    cout << prompt;
    string s;
    if (!getline(cin, s)) {   // keyboard closed (Ctrl+D): stop the program
        cout << "\n";
        exit(0);
    }
    return s;
}

// Asks again and again until the user types a whole number between lo and hi.
long long number(string prompt, long long lo, long long hi) {
    while (true) {
        string s = input(prompt);
        istringstream in(s);
        long long n;
        char extra;
        // (in >> n)      -> it must be a number        ("abc" fails)
        // !(in >> extra) -> nothing extra after it     ("12abc" fails)
        // lo..hi         -> it must be in the range    (menu 9 fails)
        if ((in >> n) && !(in >> extra) && n >= lo && n <= hi) return n;
        cout << t("Enter a valid whole number.\n", "Введите корректное целое число.\n", "یک عدد درست و کامل وارد کنید.\n");
    }
}

// true if the text has only the digits 0-9.
bool digits(string s) {
    for (char c : s)
        if (c < '0' || c > '9') return false;
    return !s.empty();
}

// Checks a month like "2026-11": 7 characters, a dash, month 1-12.
bool monthOK(string s) {
    return s.size() == 7 && s[4] == '-' &&
           digits(s.substr(0, 4)) && digits(s.substr(5, 2)) &&
           stoi(s.substr(0, 4)) >= 1900 &&
           stoi(s.substr(5, 2)) >= 1 && stoi(s.substr(5, 2)) <= 12;
}

// Checks a full date like "2026-11-28": a real day in that month (leap years too).
bool dateOK(string s) {
    if (s.size() != 10 || !monthOK(s.substr(0, 7)) || s[7] != '-' || !digits(s.substr(8))) return false;
    int y = stoi(s.substr(0, 4)), m = stoi(s.substr(5, 2)), d = stoi(s.substr(8));
    int days[] = {31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};   // days in each month
    if (y % 400 == 0 || (y % 4 == 0 && y % 100 != 0)) days[1] = 29;  // leap year: Feb has 29
    return d >= 1 && d <= days[m - 1];
}

// Today's date from the computer clock, as "YYYY-MM-DD".
string today() {
    time_t now = time(nullptr);
    tm local = *localtime(&now);
    char b[11];
    strftime(b, sizeof(b), "%Y-%m-%d", &local);
    return b;
}

// Asks for a month until it is valid.
string askMonth() {
    while (true) {
        string m = input(t("Month (YYYY-MM): ", "Месяц (ГГГГ-ММ): ", "ماه (YYYY-MM): "));
        if (monthOK(m)) return m;
        cout << t("Invalid month.\n", "Неверный месяц.\n", "ماه نادرست است.\n");
    }
}


// =====================================================================
//  4. MAIN ALGORITHM: total money spent in one month
// =====================================================================

long long total(string month) {
    long long sum = 0;
    for (const auto& e : expenses)            // go through every expense
        if (e.date.substr(0, 7) == month)     // "2026-11-28" -> "2026-11"
            sum += e.amount;                  // same month? add it
    return sum;
}


// =====================================================================
//  5. FILE: save and load, so the data stays after closing
// =====================================================================

// Safe save: write everything to a .tmp file first, then rename it.
// If the program stops in the middle, the old file is still complete.
bool save() {
    ofstream f(DATA + ".tmp");
    if (!f) return false;
    f << "BYTEFORCE1\n";                       // first line = file version
    for (const auto& c : customCategories) f << "C " << quoted(c.name) << ' ' << quoted(c.emoji) << '\n';
    for (const auto& b : budgets)          f << "B " << b.first << ' ' << b.second << '\n';
    for (const auto& r : rewards)          f << "R " << r << '\n';
    for (const auto& e : expenses)         f << "E " << e.amount << ' ' << e.category << ' ' << e.date << ' ' << quoted(e.note) << '\n';
    f.close();
    if (!f) return false;                      // writing failed: keep the old file
    return rename((DATA + ".tmp").c_str(), DATA.c_str()) == 0;
}

// Saves, and shows a warning if saving did not work.
void persist() {
    if (!save())
        cout << t("WARNING: Could not save. Keep this program open and check folder permissions.\n",
                  "ВНИМАНИЕ: Не удалось сохранить. Проверьте права на папку.\n",
                  "هشدار: ذخیره نشد. اجازه‌های پوشه را بررسی کنید.\n");
}

// Reads the file when the program starts. Every line is checked.
// If anything is wrong, return false (the program will not overwrite the file).
bool load() {
    ifstream f(DATA);
    if (!f) return true;                                   // no file yet = first run, that's OK
    string line;
    if (!getline(f, line) || line != "BYTEFORCE1") return false;
    while (getline(f, line)) {
        istringstream in(line);
        char kind;                                         // C, B, R or E
        in >> kind;
        if (kind == 'C') {                                 // C = custom category
            CustomCategory c;
            if (!(in >> quoted(c.name) >> quoted(c.emoji)) || c.name.empty() || c.name.size() > 120 ||
                c.emoji.empty() || c.emoji.size() > 40 || customCategories.size() >= 30) return false;
            customCategories.push_back(c);
        } else if (kind == 'B') {                          // B = budget of a month
            string m;
            long long b;
            if (!(in >> m >> b) || !monthOK(m) || b <= 0 || b > 1000000000000LL) return false;
            budgets[m] = b;
        } else if (kind == 'R') {                          // R = month that got XP
            string m;
            if (!(in >> m) || !monthOK(m)) return false;
            rewards.insert(m);
        } else if (kind == 'E') {                          // E = one expense
            Expense e;
            if (!(in >> e.amount >> e.category >> e.date >> quoted(e.note)) || e.amount <= 0 ||
                e.amount > 1000000000LL || e.category < 0 || e.category >= categoryCount() ||
                !dateOK(e.date) || expenses.size() >= 10000) return false;
            expenses.push_back(e);
        } else {
            return false;                                  // unknown line = broken file
        }
    }
    return true;
}


// =====================================================================
//  6. FEATURES: what the menu options do
// =====================================================================

// Ask the user for a language (1-3).
void chooseLanguage() {
    cout << "\n1. 🇬🇧 English\n2. 🇷🇺 Русский\n3. 🇦🇫 دری\n";
    lang = (int)number("Choose / Выберите / انتخاب کنید (1-3): ", 1, 3) - 1;
}

// Print one expense on one line. const& = no copy, and it can't be changed.
void show(const Expense& e, int i) {
    cout << i << " | " << e.date << " | " << e.amount << " UZS | " << category(e.category) << " | " << e.note << '\n';
}

// Menu 2: show all expenses.
void list() {
    if (expenses.empty()) cout << t("No expenses yet.\n", "Расходов пока нет.\n", "هنوز هیچ مصرفی ثبت نشده است.\n");
    for (size_t i = 0; i < expenses.size(); ++i) show(expenses[i], (int)i + 1);
}

// Menu 4: monthly report - total, each category with %, budget, warnings.
void report(string m) {
    long long sum = total(m);
    cout << "\n--- " << m << " ---\n" << t("Total: ", "Всего: ", "مجموع: ") << sum << " UZS\n";

    // Add up the money for each category of this month.
    vector<long long> cats(categoryCount(), 0);
    for (const auto& e : expenses)
        if (e.date.substr(0, 7) == m) cats[e.category] += e.amount;

    // Print each category with its percent, and find the biggest one (top).
    int top = 0;
    for (int i = 0; i < categoryCount(); i++) {
        if (cats[i] > cats[top]) top = i;
        cout << category(i) << ": " << cats[i] << " UZS";
        if (sum) cout << " (" << fixed << setprecision(1) << (100.0 * cats[i] / sum) << "%)";
        cout << '\n';
    }

    // Budget part: remaining money and warnings.
    if (budgets.count(m)) {
        long long b = budgets[m];
        cout << t("Budget: ", "Бюджет: ", "بودجه: ") << b << " UZS\n";
        cout << t("Remaining: ", "Осталось: ", "باقی‌مانده: ") << b - sum << " UZS\n";
        if (sum > b)
            cout << t("WARNING: Monthly budget exceeded!\n", "ВНИМАНИЕ: Месячный бюджет превышен!\n", "هشدار: از بودجه ماهانه بیشتر مصرف کردید!\n");
        else if (sum >= b * 0.8)
            cout << t("Careful: at least 80% of your budget is used.\n", "Осторожно: использовано не менее 80% бюджета.\n", "احتیاط: حداقل 80% بودجه شما مصرف شده است.\n");
        if (cats[0] > b * 0.4)   // cats[0] = Food
            cout << t("Tip: food exceeds 40% of your budget. Plan meals before spending.\n", "Совет: еда превышает 40% бюджета. Планируйте питание.\n", "مشوره: خوراک بیشتر از 40% بودجه شماست. پیش از خرج کردن، غذای خود را پلان کنید.\n");
    } else {
        cout << t("Set a monthly budget to enable budget warnings.\n", "Задайте месячный бюджет для предупреждений.\n", "برای دیدن هشدارها، بودجه ماهانه تعیین کنید.\n");
    }
    if (sum) cout << t("Largest category: ", "Главная категория: ", "بزرگ‌ترین کتگوری: ") << category(top) << '\n';
}

// Menu 1: add a new expense (amount, category, date, note).
void add() {
    if (expenses.size() >= 10000) {
        cout << t("Record limit reached.\n", "Достигнут лимит записей.\n", "به حد اعظمی ثبت‌ها رسیدید.\n");
        return;
    }
    Expense e;
    e.amount = number(t("Amount (whole UZS): ", "Сумма (целые UZS): ", "مبلغ (سوم، عدد کامل): "), 1, 1000000000LL);

    for (int i = 0; i < categoryCount(); i++) cout << i + 1 << ". " << category(i) << '\n';
    e.category = (int)number(t("Category: ", "Категория: ", "کتگوری: "), 1, categoryCount()) - 1;

    // The date must be real and not in the future. Empty = today.
    while (true) {
        e.date = input(t("Date YYYY-MM-DD (Enter = today): ", "Дата ГГГГ-ММ-ДД (Enter = сегодня): ", "تاریخ YYYY-MM-DD (Enter = امروز): "));
        if (e.date.empty()) e.date = today();
        if (dateOK(e.date) && e.date <= today()) break;
        cout << t("Invalid date or future date.\n", "Неверная или будущая дата.\n", "تاریخ نادرست است یا در آینده است.\n");
    }
    // A month that already got XP is closed: no new expenses there.
    if (rewards.count(e.date.substr(0, 7))) {
        cout << t("This month is closed. No new expenses can be added.\n", "Этот месяц закрыт. Новые расходы добавить нельзя.\n", "این ماه بسته شده است. مصرف جدید اضافه نمی‌شود.\n");
        return;
    }
    e.note = input(t("Note (optional): ", "Заметка (необязательно): ", "یادداشت (اختیاری): "));

    expenses.push_back(e);   // put it in the list
    persist();               // save to the file right away
    cout << t("Expense added.\n", "Расход добавлен.\n", "مصرف اضافه شد.\n");
    report(e.date.substr(0, 7));
}

// Makes English letters small: "Latte" -> "latte". Used so search ignores big/small letters.
string lower(string s) {
    for (char& c : s)
        if (c >= 'A' && c <= 'Z') c = (char)(c - 'A' + 'a');
    return s;
}

// Menu 3: search the text in date, category, amount and note (big/small letters do not matter).
void search() {
    string q = lower(input(t("Search date, category, amount or note: ", "Поиск: дата, категория, сумма или заметка: ", "جستجو در تاریخ، کتگوری، مبلغ یا یادداشت: ")));
    int found = 0;
    for (size_t i = 0; i < expenses.size(); i++) {
        const auto& e = expenses[i];
        string s = lower(e.date + " " + category(e.category) + " " + to_string(e.amount) + " " + e.note);
        if (s.find(q) != string::npos) {   // find() returns npos when the text is not there
            show(e, (int)i + 1);
            found++;
        }
    }
    cout << t("Matches: ", "Совпадений: ", "یافت شد: ") << found << '\n';
}

// Menu 5: set the budget of a month (saved in the map).
void budget() {
    string m = askMonth();
    if (rewards.count(m)) {
        cout << t("This month is closed.\n", "Этот месяц закрыт.\n", "این ماه بسته شده است.\n");
        return;
    }
    budgets[m] = number(t("Monthly budget (UZS): ", "Месячный бюджет (UZS): ", "بودجه ماهانه (سوم): "), 1, 1000000000000LL);
    persist();
    report(m);
}

// Menu 6: XP and level. A past month under budget can be closed for +100 XP.
void progress() {
    int xp = (int)rewards.size() * 100;                       // each rewarded month = 100 XP
    cout << "\nXP: " << xp << " | " << t("Level: ", "Уровень: ", "سطح: ") << 1 + xp / 300 << '\n';   // new level every 300 XP
    cout << t("Earn 100 XP by closing a past month with recorded expenses below budget. Once closed, it cannot be changed.\n",
              "Получите 100 XP: закройте прошлый месяц с расходами ниже бюджета. После закрытия он недоступен для изменений.\n",
              "یک ماه گذشته را که مصرفش کمتر از بودجه بوده ببندید و 100 XP بگیرید. ماه بسته‌شده دیگر تغییر نمی‌کند.\n");
    string m = askMonth();
    bool has = false;
    for (const auto& e : expenses)
        if (e.date.substr(0, 7) == m) has = true;

    // Rules: month is in the past, has expenses, has a budget, spent less than budget, not rewarded yet.
    if (m >= today().substr(0, 7) || !has || !budgets.count(m) || total(m) >= budgets[m] || rewards.count(m)) {
        cout << t("Not eligible: month must be past, have expenses, be below budget and not already rewarded.\n",
                  "Нельзя: месяц должен быть прошлым, содержать расходы ниже бюджета и ещё не иметь награды.\n",
                  "واجد شرایط نیست: ماه باید گذشته باشد، مصرف داشته باشد، کمتر از بودجه باشد و قبلاً جایزه نگرفته باشد.\n");
        return;
    }
    cout << t("Close this month permanently?\n", "Закрыть этот месяц окончательно?\n", "آیا این ماه را برای همیشه می‌بندید؟\n");
    if (number(t("1 = Yes, 0 = Cancel: ", "1 = Да, 0 = Отмена: ", "1 = بله، 0 = لغو: "), 0, 1) == 1) {
        rewards.insert(m);
        persist();
        cout << t("Well done! +100 XP.\n", "Отлично! +100 XP.\n", "آفرین! +100 XP.\n");
    }
}


// =====================================================================
//  7. MAIN: language -> load file -> menu loop -> save and exit
// =====================================================================

int main() {
    chooseLanguage();
    if (!load()) {   // broken file: stop, and do NOT overwrite it
        cerr << t("Data file is invalid. To protect it, the program will exit without saving.\n",
                  "Файл повреждён. Программа завершится без сохранения.\n",
                  "فایل معلومات خراب است. برای محافظت از آن، برنامه بدون ذخیره بسته می‌شود.\n");
        return 1;
    }

    while (true) {   // the menu repeats until the user picks 0
        cout << "\n====================================\n BYTE FORCE | PERSONAL EXPENSE TRACKER\n====================================\n";
        cout << "1. " << t("Add expense", "Добавить расход", "اضافه کردن مصرف")
             << "\n2. " << t("Show expenses", "Показать расходы", "نمایش مصارف")
             << "\n3. " << t("Search", "Поиск", "جستجو")
             << "\n4. " << t("Monthly report and habits", "Месячный отчёт и привычки", "گزارش ماهانه و عادت‌ها")
             << "\n5. " << t("Set monthly budget", "Установить месячный бюджет", "تعیین بودجه ماهانه")
             << "\n6. " << t("Savings rewards", "Награды за экономию", "جوایز پس‌انداز")
             << "\n7. " << t("Change language", "Сменить язык", "تغییر زبان")
             << "\n0. " << t("Save and exit", "Сохранить и выйти", "ذخیره و خروج") << '\n';

        int choice = (int)number("> ", 0, 7);   // only 0-7 is accepted
        switch (choice) {
            case 1: add();               break;
            case 2: list();              break;
            case 3: search();            break;
            case 4: report(askMonth());  break;
            case 5: budget();            break;
            case 6: progress();          break;
            case 7: chooseLanguage();    break;
            case 0:
                if (save()) return 0;    // saved: exit the program
                cout << t("Save failed. Try again.\n", "Не удалось сохранить. Повторите.\n", "ذخیره نشد. دوباره کوشش کنید.\n");
        }
    }
}
