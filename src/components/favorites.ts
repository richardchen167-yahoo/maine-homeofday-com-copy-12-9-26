import { useState, useEffect, useCallback } from 'react';

export interface FavoriteItem {
  id: string;
  title: string;
  subtitle: string;
  category: string;
  date: string;
  state: string | null;
  county: string | null;
  city: string | null;
  savedAt: number;
}

const STORAGE_KEY = 'homesofday_favorites';

function loadFromStorage(): FavoriteItem[] {
  try {
    const raw = localStorage.getItem(STORAGE_KEY);
    return raw ? JSON.parse(raw) : [];
  } catch {
    return [];
  }
}

function saveToStorage(favs: FavoriteItem[]) {
  localStorage.setItem(STORAGE_KEY, JSON.stringify(favs));
}

export function useFavorites() {
  const [favorites, setFavorites] = useState<FavoriteItem[]>(loadFromStorage);

  useEffect(() => {
    saveToStorage(favorites);
  }, [favorites]);

  const isFavorited = useCallback(
    (id: string) => favorites.some((f) => f.id === id),
    [favorites]
  );

  const toggleFavorite = useCallback(
    (item: FavoriteItem): boolean => {
      const exists = favorites.some((f) => f.id === item.id);
      if (exists) {
        setFavorites((prev) => prev.filter((f) => f.id !== item.id));
        return false;
      } else {
        setFavorites((prev) => [{ ...item, savedAt: Date.now() }, ...prev]);
        return true;
      }
    },
    [favorites]
  );

  const removeFavorite = useCallback((id: string) => {
    setFavorites((prev) => prev.filter((f) => f.id !== id));
  }, []);

  return { favorites, isFavorited, toggleFavorite, removeFavorite };
}
