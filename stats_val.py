from scipy import stats
#Проверка значимости теста


# Контроль: 600 из 5000, Treatment: 720 из 5000
control = [1] * 600 + [0] * 4400
treatment = [1] * 720 + [0] * 4280

# Хи-квадрат тест
chi2, p_value = stats.chi2_contingency([
    [600, 4400],
    [720, 4280]
])[:2]

print(f"p-value: {p_value:.4f}")
if p_value < 0.05:
    print("Результат статистически значим! Запускаем фичу.")
else:
    print("Разница не значима. Нужен больше данных или фича не работает.")