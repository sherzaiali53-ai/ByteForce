# Byte Force: Personal Expense Tracker

A C++17 console program that records daily expenses, checks a monthly budget and rewards saving.
It works in three languages (English, Russian, Uzbek) and saves everything to a text file, so
your data is still there the next time you run it.

Final group project for **Computer Programming (4-CPR-10-386)**, Central Asian University,
School of Engineering, Fall 2026–2027.

| Team Byte Force | Student ID |
| --- | --- |
| Muhammad Ali M. Doud | 260131 |
| Islom Yoldoshev | 260077 |
| Muhammad Islamov | 236328 |

## Features

- Add an expense: amount, category, date and an optional note
- Show all expenses, or search by date, category, amount or note
- Six built-in categories plus your own categories with an emoji
- Monthly report: total, spending per category with percentages, largest category
- Monthly budget with a warning at 80% and when you go over
- Savings rewards: a past month finished under budget gives 100 XP; every 300 XP is a new level
- Three languages, chosen at start and changeable from the menu
- Invalid input is rejected and asked again (letters as amounts, impossible dates, wrong menu numbers)

## How to compile and run

You need a C++17 compiler (clang++ or g++).

```bash
cd src
clang++ -std=c++17 -Wall -Wextra -pedantic main.cpp -o tracker
./tracker
```

The program saves your data in `byte_force_data.txt` in the folder you run it from.
To try it with example data first, copy the sample file next to the program:

```bash
cp ../data/sample_data.txt byte_force_data.txt
./tracker
```

## Sample input and output

Input: `1` (English), `4` (monthly report), `2026-11`, then `abc` (an invalid menu choice):

```
====================================
 BYTE FORCE | PERSONAL EXPENSE TRACKER
====================================
1. Add expense
2. Show expenses
3. Search
4. Monthly report and habits
5. Set monthly budget
6. Savings rewards
7. Change language
0. Save and exit
> Month (YYYY-MM):
--- 2026-11 ---
Total: 237000 UZS
Food: 45000 UZS (19.0%)
Transport: 12000 UZS (5.1%)
Education: 150000 UZS (63.3%)
Sport: 0 UZS (0.0%)
Entertainment: 0 UZS (0.0%)
Other: 0 UZS (0.0%)
Coffee: 30000 UZS (12.7%)
Budget: 500000 UZS
Remaining: 263000 UZS
Largest category: Education
...
> Enter a valid whole number.
```

## Screenshots

Phone version (same C++ engine) in [`docs/screenshots`](docs/screenshots).
Terminal screenshots: add them to `docs/screenshots` (for example `terminal-menu.png`, `terminal-report.png`).

## Project structure

| Folder | What is inside |
| --- | --- |
| `src/` | The C++17 console program (`main.cpp`) |
| `data/` | `sample_data.txt`, example data to try the program |
| `docs/` | Presentation slides and screenshots |
| `apps/ios/` | Extra: iPhone app. `Core.cpp` is the same tracker engine, used by the app |
| `apps/android/` | Extra: Android app (Java), using the same `Core.cpp` through JNI |
| `backend/` | Extra: SQL for the online accounts used by the phone apps |

## Data file format

Each line is one record:

```
BYTEFORCE1                       file version
C "Coffee" "☕"                    a custom category (name, emoji)
B 2026-11 500000                 a monthly budget
E 45000 0 2026-11-03 "Lunch"     an expense: amount, category number, date, note
R 2026-10                        a month that earned a reward
```

## AI assistance

Parts of this project's code and documentation were written with the help of an AI assistant
(Claude, by Anthropic). Every team member reviewed this work and can explain it. This is also
stated in our report, as the course rules require.
